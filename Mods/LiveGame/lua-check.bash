# Checks every mod's Lua with lua-language-server, against stubs of the
# game's modules (`lua-stubs.py`), and fails on any problem it reports at
# Warning or above, as configured in `Mods/flake-module.nix`. The one
# exception is `test-lua-check.lua`: each of its lines marked
# `-- expect: <code>` must report exactly that problem, which shows the check
# still catches it.
#
# Usage: lua-check [MODS_DIR]
# MODS_DIR defaults to the checkout's `Mods/`. LUA_CHECK_CONFIG is the
# lua-language-server config, which the nix wrapper sets.

mods=$(realpath "${1:-$(git rev-parse --show-toplevel)/Mods}")
work=$(mktemp -d)
trap 'rm -rf "$work"' EXIT

# Given a config in /nix/store, it takes nearly a minute longer, as if it
# read the whole store.
cp "$LUA_CHECK_CONFIG" "$work/config.json"

# It exits 1 whenever it reports a problem, which test-lua-check.lua ensures,
# so the report, not the status, says whether the check passes.
lua-language-server --check="$mods" --checklevel=Warning \
	--configpath="$work/config.json" --logpath="$work/log" --metapath="$work/meta" \
	--check_format=json --check_out_path="$work/problems.json" >"$work/progress" || true
if [[ ! -s $work/problems.json ]]; then
	cat "$work/progress" >&2
	echo "lua-check: lua-language-server wrote no report" >&2
	exit 1
fi

# One `path:line: code: message` line per problem, path relative to MODS_DIR.
jq -r --arg root "file://$mods/" '
	to_entries[]
	| (.key | ltrimstr($root)) as $path
	| .value[]
	| "\($path):\(.range.start.line + 1): \(.code): \(.message | gsub("\n"; " "))"
' "$work/problems.json" | sort -u >"$work/found"

canary=LiveGame/test-lua-check.lua
grep -nE -- '-- expect: [a-z-]+$' "$mods/$canary" |
	sed -E "s|^([0-9]+):.*-- expect: ([a-z-]+)$|$canary:\1: \2|" |
	sort -u >"$work/expected"

cut -d: -f1-3 "$work/found" | sort -u >"$work/foundKeys"
# Problems on no `-- expect:` line, then expected problems not reported.
awk -F: 'NR == FNR { expected[$0]; next } !(($1 ":" $2 ":" $3) in expected) { print "Mods/" $0 }' \
	"$work/expected" "$work/found" >"$work/unexpected"
comm -23 "$work/expected" "$work/foundKeys" |
	sed 's|^|Mods/|; s|$|: lua-language-server no longer reports this|' >>"$work/unexpected"
if [[ -s $work/unexpected ]]; then
	sort -V "$work/unexpected" >&2
	exit 1
fi
