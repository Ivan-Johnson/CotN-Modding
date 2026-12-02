# Reads the repo paths a change touches, one per line on stdin, and prints
# `none` if no live test (`itj-impure-tests`) can be affected by them, `all`
# if every test must run, or else the test files to run, one basename per
# line (e.g. `weapons.lua`), which `itj-impure-tests --files` runs alone.
# Called by `build-release` (DevTools) from the git hooks. The rules are
# Docs/Adr/0008-claim-tests-run-only-when-their-page-changes.md:
#
# * A claim test file runs when it or its page changes.
# * A code-test mod's tests (its `tests.lua` and `*-tests.lua`) run when
#   anything in that mod changes.
# * A harness path runs everything.
# * Any path no rule names runs everything, so a new kind of file fails
#   safe. So does empty input, which `build-release` never sends: when no
#   path changed, it skips the live tests itself.
#
# None of these runs a statistical test
# (Docs/Adr/0017-statistical-tests-run-only-when-asked-for.md): when a test
# file the first two rules select has one, a warning on stderr names the
# command that runs them. It finds them by the text `statistical = true`, as
# a registerTest field is written; one set any other way gets no warning.
#
# Usage: itj-impure-scope [REPO_ROOT] <paths
#        itj-impure-scope --harness-paths
# REPO_ROOT (default: the git toplevel) is the tree whose claim test and code
# test files exist.

root=${1:-$(git rev-parse --show-toplevel)}

# The test harness: the framework, the scripts that install and run the
# tests, and the flake that builds them. These win over the lists below.
harnessPrefixes=(
	"Mods/TestFramework/"
	"Mods/IpcFramework/"
	"Mods/LiveGame/install-mods.bash"
	"Mods/LiveGame/live-game-run.bash"
	"Mods/LiveGame/itj-impure-tests.bash"
	"Mods/LiveGame/itj-impure-scope.bash"
	"Mods/LiveGame/bundle-layout.lua"
	"Mods/flake-module.nix"
	"flake.nix"
	"flake.lock"
)

# `itj-impure-tests` passes this list to `git log` as pathspecs to warn when
# mainline has harness commits the checkout lacks, so each entry is a whole
# directory ending in `/` or a whole file path.
if [[ ${1:-} == --harness-paths ]]; then
	printf '%s\n' "${harnessPrefixes[@]}"
	exit 0
fi

# Paths that no live test reads. The suite installs only the code-test mods,
# ClaimTests and TestFramework, so none of these can change it; a claim page is
# matched before this list.
harmlessPrefixes=(
	"AuthoredDocs/"
	"Docs/"
	"GameData/"
	"DocDownloader/"
	"Mods/ScrapeGameData/"
)

# Mods/LiveGame/test-* are the offline tests that `nix flake check` runs,
# lua-* its Lua check, and cotn-log-idle-notify.bash is a dev-shell tool; the
# live suite reads none of them.
harmlessGlobs=(
	"*.md"
	"Mods/LiveGame/test-*"
	"Mods/LiveGame/lua-*"
	"Mods/LiveGame/cotn-log-idle-notify.bash"
	"open_files.txt"
	"Tmp/*"
)

hasPrefix() {
	local path=$1 prefix
	shift
	for prefix in "$@"; do
		if [[ $path == "$prefix"* ]]; then
			return 0
		fi
	done
	return 1
}

isHarmless() {
	local path=$1 glob
	if hasPrefix "$path" "${harmlessPrefixes[@]}"; then
		return 0
	fi
	for glob in "${harmlessGlobs[@]}"; do
		# shellcheck disable=SC2053 # The glob is meant to match as a pattern.
		if [[ $path == $glob ]]; then
			return 0
		fi
	done
	return 1
}

# Each code-test mod's test files, as they exist in the tree and as
# itj-impure-tests.bash also finds them: space-separated, keyed by mod. Each
# test file's path, keyed by its basename.
declare -A codeTestFiles=()
declare -A testFilePaths=()
shopt -s nullglob
for path in "$root"/Mods/*/tests.lua "$root"/Mods/*/*-tests.lua; do
	mod=${path%/*}
	mod=${mod##*/}
	if [[ $mod != ClaimTests ]]; then
		codeTestFiles[$mod]+="${path##*/} "
		testFilePaths[${path##*/}]=$path
	fi
done
for path in "$root"/Mods/ClaimTests/*.lua; do
	testFilePaths[${path##*/}]=$path
done
shopt -u nullglob

seen=0
harness=0
unknown=0
testFiles=()
while IFS= read -r path; do
	if [[ -z $path ]]; then
		continue
	fi
	seen=$((seen + 1))
	# The mod directory a `Mods/<mod>/...` path is in.
	mod=${path#Mods/}
	mod=${mod%%/*}
	if hasPrefix "$path" "${harnessPrefixes[@]}"; then
		harness=1
	elif [[ $path == Mods/ClaimTests/*.lua && $path != Mods/ClaimTests/*/* ]]; then
		# A deleted claim test file has nothing left to run.
		if [[ -e $root/$path ]]; then
			testFiles+=("${path##*/}")
		fi
	elif [[ $path == AuthoredDocs/Src/*.md && $path != AuthoredDocs/Src/*/* ]]; then
		# A page with no claim test file, or one deleted with its page, has
		# nothing to run.
		page=${path##*/}
		if [[ -e $root/Mods/ClaimTests/${page%.md}.lua ]]; then
			testFiles+=("${page%.md}.lua")
		fi
	elif [[ $path == Mods/*/* && -n ${codeTestFiles[$mod]:-} ]]; then
		if [[ $path == *.md ]]; then
			continue
		fi
		read -ra files <<<"${codeTestFiles[$mod]}"
		testFiles+=("${files[@]}")
	elif ! isHarmless "$path"; then
		unknown=1
	fi
done

# The selected files with a statistical test, registered with
# `statistical = true`.
statisticalFiles=()
if ((${#testFiles[@]} > 0)); then
	mapfile -t testFiles < <(printf '%s\n' "${testFiles[@]}" | sort -u)
fi
for file in "${testFiles[@]}"; do
	if grep -qE '(^|[^[:alnum:]_])statistical = true' "${testFilePaths[$file]}"; then
		statisticalFiles+=("$file")
	fi
done
if ((${#statisticalFiles[@]} > 0)); then
	statisticalList=$(paste -sd, - < <(printf '%s\n' "${statisticalFiles[@]}"))
	echo "itj-impure-scope: warning: these files' statistical tests do not run; run them with:" \
		"nix run .#itj-impure-tests -- --statistical --files $statisticalList" >&2
fi

if ((seen == 0 || harness || unknown)); then
	echo all
elif ((${#testFiles[@]} == 0)); then
	echo none
else
	printf '%s\n' "${testFiles[@]}"
fi
