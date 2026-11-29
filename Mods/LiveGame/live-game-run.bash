# The one way to drive the live game (ADR 0009). Takes the game-instance lock
# for this call, installs the named mods into the bundle, forces a reload, and
# with --until or COMMAND checks that the game loaded the new copy. With
# --until it then waits for a log line and prints the new NecroDancer.log
# lines; with COMMAND it runs COMMAND while it still holds the lock.
#
# Usage: live-game-run [--until LINE] [--timeout S] [--stall S] MOD...
#        live-game-run MOD... -- COMMAND [ARG...]
#
#   --until LINE        wait for the reload, then for a new log line
#                       containing LINE, then print every log line the call
#                       added on stdout
#   --timeout S         give up waiting for LINE after S seconds
#   --stall S           give up once the log gains nothing for S seconds,
#                       since a crashed or hung game logs nothing; the
#                       longest silence inside a healthy test run was 36 s,
#                       hence the default 120; 0 turns the check off
#   -- COMMAND [ARG...] wait for the reload, then run COMMAND, such as
#                       `test-harness run`, which talks to the installed
#                       mods. It inherits the lock on the descriptor that
#                       ITJ_GAME_LOCK_FD names, and ITJ_GAME_LOG_OFFSET, the
#                       log's size in bytes before the install, and owns
#                       stdout. SIGINT, SIGTERM and SIGHUP pass on to it, and
#                       it gets SIGTERM if this call dies. A process it
#                       leaves running keeps the lock.
#
# The reload goes through <first MOD>/<first MOD>.lua: the install makes it
# print "[install-mods] loaded <token>" with a token fresh to this call, so a
# game that loads the new copy logs it; it must run when the mod loads.
#
# Without --until or COMMAND, it installs and returns, before the game loads
# anything. With either it also fails when a script in the bundle fails to
# load, which can leave the game on its error screen until a good install
# loads; --until fails at once.
# Exit status: 0 when the install succeeded and LINE (if given) appeared, 1
# when LINE timed out, 2 when the game stopped responding, 3 when the call
# failed before waiting (bad usage, a missing variable, log or lock directory,
# the lock busy, or a failed install), 4 when the game kept logging but did
# not load the new copy of the reload file in time, and 5 when a bundled
# script failed to load. Otherwise COMMAND's status. Progress goes to stderr.
#
# History: each call that takes the lock appends two JSON lines to the
# history file, both keyed by the call's reload token: "start" once it holds
# the lock, and "end" when it exits, so a start with no end is a call that
# was killed. A call that gives up on a busy lock appends one "busy" line.
# The fields are named in recordStart and recordEnd. Times are UTC: "at" and
# "installed_at" from this machine's clock, the fields ending in "_logged"
# and "log_started" copied from NecroDancer.log's own timestamps. Once the
# file passes 5 MB it moves to <file>.1, replacing the last one. A failure to
# write the history warns on stderr and never changes the exit status.
#
# Environment:
#   COTN_LOG                       the game's NecroDancer.log
#   COTN_LOCAL_MODS_DIR            the game's local mods directory
#   ITJ_MODS_ROOT                  default <git toplevel>/Mods
#   ITJ_BUNDLE_NAME                the bundle mod's name (default DevBundle)
#   ITJ_GAME_LOCK_FILE             default itj-game.lock in the game's mods dir
#   ITJ_GAME_HISTORY_FILE          default itj-game-history.jsonl beside the
#                                  lock file
#   ITJ_GAME_LOCK_TIMEOUT_SECONDS  wait for another caller's lock (default
#                                  the default --timeout, not this call's, so
#                                  a caller outwaits one whole pass of another)
#   ITJ_GAME_TIMEOUT_SECONDS       the default --timeout (900)
#   ITJ_GAME_STALL_SECONDS         the default --stall (120)
#   ITJ_GAME_RELOAD_SECONDS        how long --until waits for the reload
#                                  token (default 30; a reload takes about
#                                  1 s)
#   ITJ_BUNDLE_STAMP_ALL           "1" to make every installed Lua file
#                                  print the token with its path, not just
#                                  the reload file, which reloads every file
#                                  on each install. With --until, once the
#                                  wait ends, stderr names each file that
#                                  never printed this call's token and each
#                                  that printed an older one. A diagnostic
#                                  for reloads that load only part of an
#                                  install; it does not change the exit
#                                  status. The dev shell sets it.

usage() {
	echo "live-game-run: $1" >&2
	echo "usage: live-game-run [--until LINE] [--timeout S] [--stall S] MOD... [-- COMMAND [ARG...]]" >&2
	exit 3
}

untilLine=""
defaultTimeout=${ITJ_GAME_TIMEOUT_SECONDS:-900}
timeoutSeconds=$defaultTimeout
stallSeconds=${ITJ_GAME_STALL_SECONDS:-120}
reloadSeconds=${ITJ_GAME_RELOAD_SECONDS:-30}
bundleName=${ITJ_BUNDLE_NAME:-DevBundle}
mods=()
command=()
while (($# > 0)); do
	case $1 in
	--)
		shift
		command=("$@")
		if ((${#command[@]} == 0)); then
			usage "-- needs a COMMAND"
		fi
		break
		;;
	--until | --timeout | --stall)
		if (($# < 2)); then
			usage "$1 needs a value"
		fi
		case $1 in
		--until)
			untilLine=$2
			;;
		--timeout)
			timeoutSeconds=$2
			;;
		--stall)
			stallSeconds=$2
			;;
		esac
		shift 2
		;;
	-*)
		usage "unknown option '$1'"
		;;
	*)
		mods+=("$1")
		shift
		;;
	esac
done

if ((${#mods[@]} == 0)); then
	usage "name at least one mod"
fi
if [[ ! $timeoutSeconds =~ ^[0-9]+$ || ! $stallSeconds =~ ^[0-9]+$ ]]; then
	usage "--timeout and --stall take whole seconds"
fi
if [[ ! $reloadSeconds =~ ^[0-9]+$ ]]; then
	usage "ITJ_GAME_RELOAD_SECONDS takes whole seconds"
fi
if [[ -n $untilLine ]] && ((${#command[@]} > 0)); then
	usage "--until and COMMAND do not go together"
fi
reload="${mods[0]}/${mods[0]}.lua"

# Under set -u a missing variable or file would exit 1, which reads as a
# timeout, so check them before taking the lock.
if [[ -z ${COTN_LOCAL_MODS_DIR:-} ]]; then
	echo "live-game-run: COTN_LOCAL_MODS_DIR is not set; it names the game's local mods directory" >&2
	exit 3
fi
if [[ -z ${COTN_LOG:-} ]]; then
	echo "live-game-run: COTN_LOG is not set; it names the game's NecroDancer.log" >&2
	exit 3
fi
if [[ ! -r $COTN_LOG ]]; then
	echo "live-game-run: cannot read the game log COTN_LOG=$COTN_LOG" >&2
	exit 3
fi

lockFile=${ITJ_GAME_LOCK_FILE:-${COTN_LOCAL_MODS_DIR%/}/itj-game.lock}
lockTimeout=${ITJ_GAME_LOCK_TIMEOUT_SECONDS:-$defaultTimeout}
if [[ ! -d $(dirname "$lockFile") ]]; then
	echo "live-game-run: the lock file's directory does not exist: $lockFile" >&2
	exit 3
fi
historyFile=${ITJ_GAME_HISTORY_FILE:-$(dirname "$lockFile")/itj-game-history.jsonl}

utcNow() {
	date -u +%Y-%m-%dT%H:%M:%S.%3NZ
}

# appendHistory: appends stdin, the one JSON line jq built, to the history.
# Every caller runs `jq ... | appendHistory` in an || list, which turns
# errexit off inside it, so a failure here (a full disk, a missing
# directory, a jq error) cannot end the call.
appendHistory() {
	cat 2>/dev/null >>"$historyFile"
}

historyFailed() {
	echo "live-game-run: could not append to the history $historyFile" >&2
}

# logStarted: the timestamp on the log's first line. The game rewrites its
# log when it starts, so it names the game session, and a change during a
# call means a restart.
stampPattern='^\[([^]]*)\]'
logStarted() {
	local first=""
	read -r first <"$COTN_LOG" || true
	if [[ $first =~ $stampPattern ]]; then
		echo "${BASH_REMATCH[1]}"
	fi
}

if ! exec 9>>"$lockFile"; then
	echo "live-game-run: cannot open the lock file $lockFile" >&2
	exit 3
fi
lockWaitStart=$(date +%s)
if ! flock --timeout "$lockTimeout" 9; then
	echo "live-game-run: the game is busy; gave up after ${lockTimeout}s waiting for $lockFile. Holder:" >&2
	cat "$lockFile" >&2
	jq -cn --arg at "$(utcNow)" --argjson pid "$$" --arg mods "${mods[*]}" \
		--arg holder "$(cat "$lockFile")" \
		'{v: 1, event: "busy", at: $at, pid: $pid, mods: ($mods | split(" ")), holder: $holder}' |
		appendHistory || historyFailed
	exit 3
fi
callStart=$(date +%s)
lockWaited=$((callStart - lockWaitStart))
echo "pid=$$ command=live-game-run mods=${mods[*]} started=$(date -Is)" >"$lockFile"

# Only a lock holder moves the file, so no other call's start or end line
# lands in the old file mid-call.
historySize=$(stat -c %s "$historyFile" 2>/dev/null) || historySize=0
if ((historySize > 5000000)); then
	mv -f "$historyFile" "$historyFile.1" 2>/dev/null || historyFailed
fi

baseline=$(wc -l <"$COTN_LOG")
baselineBytes=$(stat -c %s "$COTN_LOG")
reloadToken="$(date +%s%N)-$$"

# recordStart: appends the "start" line: who called, with what, and where
# the game's log stood.
recordStart() {
	local modsRoot head parent
	modsRoot=${ITJ_MODS_ROOT:-$(git rev-parse --show-toplevel 2>/dev/null)/Mods}
	head=$(git -C "$modsRoot" rev-parse HEAD 2>/dev/null) || head=""
	parent=$(tr '\0' ' ' <"/proc/$PPID/cmdline" 2>/dev/null) || parent=""
	jq -cn \
		--arg token "$reloadToken" --arg at "$(utcNow)" \
		--argjson pid "$$" --argjson ppid "$PPID" --arg parent "${parent:0:300}" \
		--arg session "${CLAUDE_CODE_SESSION_ID:-}" \
		--arg modsRoot "$modsRoot" --arg head "$head" --arg mods "${mods[*]}" \
		--arg until "$untilLine" --argjson timeout "$timeoutSeconds" \
		--argjson stall "$stallSeconds" --arg reload "$reload" \
		--argjson lockWaited "$lockWaited" --arg logStarted "$(logStarted)" \
		--argjson logLines "$baseline" \
		'{v: 1, event: "start", token: $token, at: $at, pid: $pid, ppid: $ppid,
		parent: $parent, session: $session, mods_root: $modsRoot, head: $head,
		mods: ($mods | split(" ")), command: $ARGS.positional, until: $until,
		timeout: $timeout, stall: $stall, reload: $reload,
		lock_waited: $lockWaited, log_started: $logStarted, log_lines: $logLines}' \
		--args -- "${command[@]}" |
		appendHistory
}

# shellcheck disable=SC2329 # onExit runs it.
# recordEnd STATUS: appends the "end" line: the exit status, what the
# install changed, and what the game logged during the call, so a stuck
# install shows as an empty token_logged.
recordEnd() {
	local bundle="null" fields=()
	# Summarises install-mods's itemized changes: counts of the files it
	# added, removed and rewrote, then the added and removed paths, each
	# added or removed directory standing for its contents, at most 20 of
	# each.
	if [[ -n $installedAt && -n $changesFile ]]; then
		bundle=$(jq -cRn '[inputs | select(length > 12 and .[12:] != "./") | {code: .[0:11], path: .[12:]}]
			| map(.kind = (if (.code | startswith("*deleting")) then "removed"
				elif .code[2:11] == "+++++++++" then "added"
				elif (.code[1:2] | IN("f", "L")) then "changed"
				else empty end))
			| def files: map(select(.path | endswith("/") | not)) | length;
			def tops: map(.path) as $all
				| map(.path | select(. as $p | $all
					| any(. as $d | $d != $p and ($d | endswith("/")) and ($p | startswith($d))) | not))
				| .[0:20];
			map(select(.kind == "added")) as $added
			| map(select(.kind == "removed")) as $removed
			| {added: ($added | files), removed: ($removed | files),
				changed: (map(select(.kind == "changed")) | length),
				added_paths: ($added | tops), removed_paths: ($removed | tops)}' \
			<"$changesFile" 2>/dev/null) || bundle="null"
	fi
	# One pass over the lines this call added: their count, the reload token
	# lines, the first until line, full mod reloads, and the last line.
	mapfile -t fields < <(
		HISTORY_TOKEN="[install-mods] loaded $reloadToken" HISTORY_UNTIL=$untilLine \
			awk -v from=$((baseline + 1)) '
			function stamp(line) {
				return match(line, /^\[[^]]*\]/) ? substr(line, 2, RLENGTH - 2) : ""
			}
			NR < from { next }
			{ added++; last = $0 }
			index($0, ENVIRON["HISTORY_TOKEN"]) { tokens++; if (tokenAt == "") tokenAt = stamp($0) }
			ENVIRON["HISTORY_UNTIL"] != "" && untilAt == "" && index($0, ENVIRON["HISTORY_UNTIL"]) { untilAt = stamp($0) }
			/\[ModLoader\] \[info\] Mounting unpacked mod / { mounts++ }
			END { print added + 0; print tokens + 0; print mounts + 0; print tokenAt; print untilAt; print stamp(last) }
		' "$COTN_LOG" 2>/dev/null
	)
	jq -cn \
		--arg token "$reloadToken" --arg at "$(utcNow)" --argjson pid "$$" \
		--argjson status "$1" --argjson seconds "$(($(date +%s) - callStart))" \
		--arg installedAt "$installedAt" --argjson bundle "$bundle" \
		--arg logLinesAdded "${fields[0]:-}" --arg tokenLines "${fields[1]:-}" \
		--arg mounts "${fields[2]:-}" --arg tokenLogged "${fields[3]:-}" \
		--arg untilLogged "${fields[4]:-}" --arg logLast "${fields[5]:-}" \
		--arg logStarted "$(logStarted)" \
		'{v: 1, event: "end", token: $token, at: $at, pid: $pid, status: $status,
		seconds: $seconds, installed_at: $installedAt, bundle: $bundle,
		token_logged: $tokenLogged, token_lines: ($tokenLines | tonumber? // null),
		until_logged: $untilLogged, mounts: ($mounts | tonumber? // null),
		log_lines_added: ($logLinesAdded | tonumber? // null),
		log_last_logged: $logLast, log_started: $logStarted}' |
		appendHistory
}

installedAt=""
changesFile=$(mktemp 2>/dev/null) || changesFile=""
# exitOnSignals: makes a signal end the call through an explicit exit, so the
# end line and the caller both see 128 plus its number; only SIGKILL skips
# onExit, which leaves the start line without its end.
exitOnSignals() {
	trap 'exit 129' HUP
	trap 'exit 130' INT
	trap 'exit 143' TERM
}
exitOnSignals
# shellcheck disable=SC2329 # The EXIT trap runs it.
onExit() {
	local status=$?
	recordEnd "$status" || historyFailed
	if [[ -n $changesFile ]]; then
		rm -f "$changesFile"
	fi
	exit "$status"
}
trap onExit EXIT
recordStart || historyFailed

# install-mods's stdout would mix into the log lines this prints.
export ITJ_BUNDLE_NAME=$bundleName
export ITJ_BUNDLE_RELOAD_TRIGGER=$reload
export ITJ_BUNDLE_RELOAD_TOKEN=$reloadToken
export ITJ_BUNDLE_CHANGES_FILE=$changesFile
if ! install-mods "${mods[@]}" >&2; then
	exit 3
fi
installedAt=$(utcNow)

if [[ -z $untilLine ]] && ((${#command[@]} == 0)); then
	exit 0
fi

# Only this call installs while it holds the lock, so a load error after the
# baseline comes from this call's bundle. Other mods' load errors, and errors
# a bundled script raises after it loaded, do not match.
loadError="Error loading script '$bundleName."

# newLinesMatching PATTERN...: prints the log lines this call added that
# contain any PATTERN. grep reads all its input rather than quitting at the
# first match (no -q), so tail never dies of SIGPIPE, which pipefail would
# turn into a miss.
newLinesMatching() {
	local pattern patterns=()
	for pattern in "$@"; do
		patterns+=(-e "$pattern")
	done
	tail -n "+$((baseline + 1))" "$COTN_LOG" | grep -F "${patterns[@]}" || true
}

# waitForLine LINE TIMEOUT: polls the log lines after the baseline for LINE,
# rather than sleeping a guessed time. Returns 5 once a bundled script fails
# to load, 1 after TIMEOUT seconds and 2 once the log has gained no bytes for
# stallSeconds. A script that fails to load before the reload file runs
# leaves no token, so the reload wait watches for load errors too.
waitForLine() {
	local line=$1 timeout=$2
	local start now lastSize size lastChange matches
	start=$(date +%s)
	lastChange=$start
	lastSize=$(stat -c %s "$COTN_LOG")
	while true; do
		matches=$(newLinesMatching "$line" "$loadError")
		if [[ $matches == *"$loadError"* ]]; then
			return 5
		fi
		if [[ -n $matches ]]; then
			return 0
		fi
		sleep 0.1
		now=$(date +%s)
		size=$(stat -c %s "$COTN_LOG")
		if ((size != lastSize)); then
			lastSize=$size
			lastChange=$now
		fi
		if ((stallSeconds > 0 && now - lastChange >= stallSeconds)); then
			return 2
		fi
		if ((now - start >= timeout)); then
			return 1
		fi
	done
}

# runCommand: runs COMMAND with the lock and the log offset, passing on the
# signals that would end this call, and returns its status. setpriv sends it
# SIGTERM if this call dies without passing one on, e.g. of SIGKILL.
runCommand() {
	local pid status signal
	export ITJ_GAME_LOCK_FD=9
	export ITJ_GAME_LOG_OFFSET=$baselineBytes
	setpriv --pdeathsig TERM -- "${command[@]}" &
	pid=$!
	for signal in INT TERM HUP; do
		# shellcheck disable=SC2064 # pid and signal are fixed now
		trap "kill -$signal $pid 2>/dev/null" "$signal"
	done
	# A trapped signal ends the wait early, so wait again until COMMAND exits.
	status=0
	wait "$pid" || status=$?
	while ((status > 128)) && kill -0 "$pid" 2>/dev/null; do
		status=0
		wait "$pid" || status=$?
	done
	exitOnSignals
	return "$status"
}

SECONDS=0
waitStatus=0
# Once COMMAND has run, its status is its own, and it has said why it failed.
ranCommand=0
# The game can stop noticing changes to the bundle while still running and
# logging, and then never reloads, so a stale copy of the mods would answer
# the wait. The token is fresh to this call, so seeing it shows the game
# loaded the copy just installed.
waitForLine "[install-mods] loaded $reloadToken" "$reloadSeconds" || waitStatus=$?
if ((waitStatus == 1)); then
	waitStatus=4
	echo "live-game-run: the game did not load the installed mods within ${reloadSeconds}s: $reload never printed its reload token. The game has likely stopped noticing changes to $bundleName; turn $bundleName off and on in the game's mods menu, or restart the game, and re-run." >&2
elif ((waitStatus == 0)) && ((${#command[@]} > 0)); then
	ranCommand=1
	runCommand || waitStatus=$?
elif ((waitStatus == 0)); then
	waitForLine "$untilLine" "$timeoutSeconds" || waitStatus=$?
fi
# A script that fails to load without stopping the game lets the suite
# finish without its tests.
if ((waitStatus == 0 || ranCommand)) && [[ -n $(newLinesMatching "$loadError") ]]; then
	waitStatus=5
fi
if ((waitStatus == 5)); then
	# Let the error's traceback land in the log.
	sleep 1
	script=$(newLinesMatching "$loadError" | head -n 1 | sed "s/.*Error loading script '\([^']*\)'.*/\1/")
	# The bundle keeps each source line's number, so the cause names the
	# source file and line.
	causePrefix="[LocalGame] [error] $bundleName/"
	cause=$(newLinesMatching "$causePrefix" | head -n 1)
	if [[ -n $cause ]]; then
		from=$causePrefix
		cause="Mods/${cause#*"$causePrefix"}"
	else
		from=$loadError
		cause="the game logged no message"
	fi
	echo "live-game-run: the game failed to load $script: $cause. Fix it and re-run; a good install clears the game's error screen. Log lines from the error:" >&2
	tail -n "+$((baseline + 1))" "$COTN_LOG" | grep -F -A 29 -m 1 "$from" >&2 || true
elif ((ranCommand)); then
	# COMMAND has said why it failed; the messages below are for --until.
	:
elif ((waitStatus == 1)); then
	echo "live-game-run: timed out after ${timeoutSeconds}s waiting for '$untilLine'" >&2
elif ((waitStatus == 2)); then
	echo "live-game-run: game not responding (no new NecroDancer.log line for ${stallSeconds}s); restart the game and re-run. Last log lines:" >&2
	tail -n 20 "$COTN_LOG" >&2
fi

# reportStamps: under ITJ_BUNDLE_STAMP_ALL, names on stderr each installed
# Lua file that has not printed this call's token, and each stamped line with
# an older token that the log gained since the install.
reportStamps() {
	local bundleDir=${COTN_LOCAL_MODS_DIR%/}/$bundleName
	local stamps file stale total=0 missing=()
	stamps=$(tail -n "+$((baseline + 1))" "$COTN_LOG" | grep -oE '\[install-mods\] loaded [^ "]+ [^ "]+' || true)
	shopt -s globstar nullglob
	for file in "$bundleDir"/*/**/*.lua; do
		file=${file#"$bundleDir"/}
		total=$((total + 1))
		if ! grep -qxF "[install-mods] loaded $reloadToken $file" <<<"$stamps"; then
			missing+=("$file")
		fi
	done
	echo "live-game-run: stamp check: $((total - ${#missing[@]})) of $total installed Lua files printed token $reloadToken" >&2
	if ((${#missing[@]} > 0)); then
		echo "live-game-run: stamp check: never printed it: ${missing[*]}" >&2
	fi
	stale=$(grep -vF "[install-mods] loaded $reloadToken " <<<"$stamps" | sort -u || true)
	if [[ -n $stale ]]; then
		echo "live-game-run: stamp check: older tokens printed since the install:" >&2
		echo "${stale//\[install-mods\] loaded /  }" >&2
	fi
}

if [[ ${ITJ_BUNDLE_STAMP_ALL:-} == 1 ]] && ((waitStatus != 4 && waitStatus != 5)); then
	reportStamps
fi

if ((${#command[@]} == 0)); then
	tail -n "+$((baseline + 1))" "$COTN_LOG"
fi
echo "live-game-run: ${mods[*]} took ${SECONDS} of ${timeoutSeconds} s" >&2
exit "$waitStatus"
