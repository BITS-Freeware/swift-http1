#!/bin/sh
# Run exactly what CI runs: build the package and run the test suite.
# M0: swift build + swift test. Later milestones add a quick mode and a
# benchmark; the full mode always runs everything.
set -eu
cd "$(dirname "$0")/.."

swift build
export HTTP1_FUZZ_INPUTS=${HTTP1_FUZZ_INPUTS:-5000}
swift test

# Quick benchmark in check.sh (full mode: HTTP1_BENCH_ITER=1000000).
export HTTP1_BENCH_ITER=${HTTP1_BENCH_ITER:-10000}
swift run --package-path . bench
