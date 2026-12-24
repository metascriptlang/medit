#!/bin/sh
# The land gate of CLAUDE.md §Gate: every test file, the bridge tests, the open bench at 100 MB, then the desktop and both web builds.
set -e
cd "$(dirname "$0")/.."
mkdir -p out
for f in $(grep -rlE '^[[:space:]]*test "' src); do
	msc test "$f" > out/gate-test.log 2>&1 || { grep -E "^ *(×|AssertionError|at )|error" out/gate-test.log | head -20; echo "gate: red in $f"; exit 1; }
	echo "gate: green $f"
done
node --test scripts/lspBridgeFiles.test.mjs > out/gate-bridge.log 2>&1 || { tail -30 out/gate-bridge.log; echo "gate: the bridge tests are red"; exit 1; }
echo "gate: bridge tests green"
msc run --release scripts/openBench.ms -- 100 > out/gate-bench.log 2>&1 || { tail -8 out/gate-bench.log; echo "gate: the open bench is red"; exit 1; }
echo "gate: open bench within budget at 100 MB"
msc build src/app/medic.ms --output=out/medic.exe > out/gate-desktop.log 2>&1 || { tail -20 out/gate-desktop.log; echo "gate: desktop build failed"; exit 1; }
echo "gate: desktop built"
sh scripts/buildWeb.sh gl wgpu > out/gate-web.log 2>&1 || { tail -20 out/gate-web.log; echo "gate: web build failed"; exit 1; }
echo "gate: web gl and wgpu built"
