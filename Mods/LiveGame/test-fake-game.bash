# Sourced by the offline tests of live-game-run and itj-impure-tests, not a
# test itself: a fake game that "loads" each install by logging the reload
# token install-mods puts at the start of the reload file, as the real game
# does when it runs that file.
#
# startFakeGame BUNDLE LOG FROZEN [CALLS]: polls the Lua files in BUNDLE in the
# background and appends each new token's line to LOG, except while the file
# FROZEN exists, as a game that stopped noticing changes would. Sets
# fakeGamePid; the caller kills it.
#
# Given the directory CALLS, it also stands in for TestFramework's
# `test-harness` channel (Mods/IpcFramework/ipc.lua has the format): it saves
# the JSON of the Nth `run` call as CALLS/run-N.json, and answers it with the
# result held in CALLS/reply once that file appears, or with the error held in
# CALLS/error once that one does, deleting the file. It
# saves the Nth `stop` call as CALLS/stop-N.json and answers it at once, with
# {"stopped":true}, after logging the line the real channel logs.
startFakeGame() {
	local bundle=$1 log=$2 frozen=$3 calls=${4:-}
	(
		local file token in lines line session text id
		local seen=""
		local handled=0
		local runs=0
		local stops=0
		local pending=""
		in="$bundle/TestFramework/ipc-test-harness-in.txt"
		# reply SESSION JSON: logs the channel's message to SESSION.
		reply() {
			echo "[Debug] [info] \"[Ipc] test-harness $1 $(printf '%s' "$2" | base64 -w 0)\"" >>"$log"
		}
		while true; do
			if [ ! -e "$frozen" ]; then
				for file in "$bundle"/*/*.lua; do
					if [ ! -e "$file" ]; then
						continue
					fi
					token=$(sed -n '1s/^print("\[install-mods\] loaded \([^"]*\)").*/\1/p' "$file")
					if [ -n "$token" ] && [[ " $seen " != *" $token "* ]]; then
						seen="$seen $token"
						echo "[Debug] [info] \"[install-mods] loaded $token\"" >>"$log"
					fi
				done
			fi
			if [ -n "$calls" ]; then
				# A reinstall deletes the channel's file.
				if [ ! -e "$in" ]; then
					handled=0
				fi
				lines=$( (cat "$in" 2>/dev/null || true) | wc -l)
				while ((handled < lines)); do
					handled=$((handled + 1))
					line=$(sed -n "${handled}p" "$in")
					session=${line%% *}
					text=${line#* msg }
					if [[ $text == "$line" ]]; then
						# A closed session's run gets no reply; the reply
						# waits for the next run.
						if [[ $line == "$session close" && ${pending% *} == "$session" ]]; then
							pending=""
						fi
						continue
					fi
					id=$(sed -n 's/^{"call":\([0-9]*\),.*/\1/p' <<<"$text")
					if [[ $text == *'"proc":"run"'* ]]; then
						runs=$((runs + 1))
						echo "$text" >"$calls/run-$runs.json"
						pending="$session $id"
					elif [[ $text == *'"proc":"stop"'* ]]; then
						stops=$((stops + 1))
						echo "$text" >"$calls/stop-$stops.json"
						echo '[Debug] [info] "[TestFramework] Test suite stopped: stop requested"' >>"$log"
						reply "$session" "{\"call\":$id,\"result\":{\"stopped\":true}}"
					fi
				done
				if [ -n "$pending" ] && [ -e "$calls/reply" ]; then
					reply "${pending% *}" "{\"call\":${pending#* },\"result\":$(cat "$calls/reply")}"
					rm "$calls/reply"
					pending=""
				elif [ -n "$pending" ] && [ -e "$calls/error" ]; then
					reply "${pending% *}" "{\"call\":${pending#* },\"error\":$(cat "$calls/error")}"
					rm "$calls/error"
					pending=""
				fi
			fi
			sleep 0.1
		done
	) &
	fakeGamePid=$!
}
