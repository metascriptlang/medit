#!/bin/sh
# The land gate of CLAUDE.md §Gate. Names of its parts run only those: tests bridge bench desktop gl wgpu.
set -e
cd "$(dirname "$0")/.."
mkdir -p out
[ $# -gt 0 ] || set -- tests bridge bench desktop gl wgpu

red() { tail -20 "$1"; echo "gate: $2"; exit 1; }

indexTests() {
	dir=$1; shift
	(cd "$dir" && find . -name '*.ms' ! -name gateTests.ms "$@" -exec grep -lE '^[[:space:]]*test "' {} + | sort |
		sed 's/^\(.*\)\.ms$/import "\1";/') > "$dir/gateTests.ms"
}

runTests() {
	msc test "$1/gateTests.ms" --cache-dir="out/gate-cache-$2" > "out/gate-$2.log" 2>&1 || {
		grep -E '^ *(×|AssertionError|at )|error' "out/gate-$2.log" | head -20
		echo "gate: $2 tests are red"
		return 1
	}
	echo "gate: $2 tests green, $(grep -c . "$1/gateTests.ms") files,$(grep -E '^ +Tests ' "out/gate-$2.log" | sed 's/ *Tests//')"
}

for part in "$@"; do
	case "$part" in
	tests)
		trap 'rm -f src/gateTests.ms src/app/gateTests.ms' EXIT
		indexTests src ! -path './app/*'
		indexTests src/app
		runTests src headless & headless=$!
		runTests src/app app & app=$!
		failed=0
		wait $headless || failed=1
		wait $app || failed=1
		[ $failed -eq 0 ] || exit 1
		;;
	bridge)
		node --test scripts/lspBridgeFiles.test.mjs > out/gate-bridge.log 2>&1 || red out/gate-bridge.log "the bridge tests are red"
		echo "gate: bridge tests green"
		;;
	bench)
		msc run --release scripts/openBench.ms -- 100 > out/gate-bench.log 2>&1 || red out/gate-bench.log "the open bench is red"
		echo "gate: open bench within budget at 100 MB"
		;;
	desktop)
		msc build src/app/medic.ms --output=out/medic.exe > out/gate-desktop.log 2>&1 || red out/gate-desktop.log "desktop build failed"
		echo "gate: desktop built"
		;;
	gl | wgpu)
		sh scripts/buildWeb.sh "$part" > "out/gate-$part.log" 2>&1 || red "out/gate-$part.log" "web $part build failed"
		echo "gate: web $part built"
		;;
	*)
		echo "gate: no part named $part"
		exit 1
		;;
	esac
done
