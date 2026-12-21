#!/usr/bin/env bash
# T62 performance smoke: builds a Release app (testability on, coverage off, so numbers are not inflated by
# instrumentation), runs the performance tests on the simulator and gates every metric with perf-check.py against
# ios/JovraTests/Performance/performance-thresholds.json. Prints one PERF line per metric and the simulator model
# (never its identifier).
#
# Usage: scripts/ios/perf-smoke.sh [--long | --recording-minutes N] [--no-ui] [--json-out FILE]
#   --long                 adds the 30-minute fixture-camera recording (the nightly job, not the PR gate)
#   --recording-minutes N  the same recording for N minutes (a local check of the harness; not the gate)
#   --no-ui                only the hosted tests (refold, seek, recording); skips cold launch and scrolling
#   --json-out FILE        writes perf-check's table as JSON
#
# Environment: SIMULATOR_ID (your own simulator), DERIVED_DATA (inside your worktree), PERF_UNSIGNED=1 on a runner
# with no signing identity.
set -euo pipefail
source "$(dirname "$0")/common.sh"

MINUTES=""
UI=1
JSON_OUT=""
while [ $# -gt 0 ]; do
  case "$1" in
    --long) MINUTES=30; shift ;;
    --recording-minutes) [ $# -ge 2 ] || { echo "$1 needs whole minutes" >&2; exit 2; }; MINUTES="$2"; shift 2 ;;
    --no-ui) UI=0; shift ;;
    --json-out) [ $# -ge 2 ] || { echo "$1 needs a file" >&2; exit 2; }; JSON_OUT="$2"; shift 2 ;;
    *) echo "unknown option $1" >&2; exit 2 ;;
  esac
done
case "$MINUTES" in ""|[1-9]|[1-5][0-9]|60) ;; *) echo "--recording-minutes takes 1 to 60" >&2; exit 2 ;; esac

TESTS=(
  JovraTests/PerformanceBudgetTests
  JovraTests/RefoldPerformanceTests
  JovraTests/ReplaySeekPerformanceTests
  JovraTests/RecordingMemoryPerformanceTests
)
REQUIRE="refold,replaySeekP95"
if [ "$UI" = 1 ]; then
  TESTS+=(JovraUITests/PerformanceSmokeUITests)
  REQUIRE+=",coldLaunch,libraryScrollHitchRatio"
fi
if [ -n "$MINUTES" ]; then REQUIRE+=",recordingPeakMemory,recordingMemoryGrowth"; fi

# JOVRA_UI_TEST_HOOKS: the UI tests launch with -library library200 and -startRoute, which a shipped Release build
# ignores (W1-02); like scripts/ios/release-reachability-test.sh, this build parses them and DEBUG stays unset.
BUILD_FLAGS=(-configuration Release ENABLE_TESTABILITY=YES ONLY_ACTIVE_ARCH=YES -enableCodeCoverage NO
  SWIFT_ACTIVE_COMPILATION_CONDITIONS=JOVRA_UI_TEST_HOOKS)
# A hosted CI runner has no signing identity (as in ios-app.yml).
if [ "${PERF_UNSIGNED:-0}" = 1 ]; then BUILD_FLAGS+=(CODE_SIGNING_ALLOWED=NO); fi
"$(dirname "$0")/generate.sh"
boot_simulator

echo "==> build for testing (Release, testability on, coverage off) on $SIMULATOR_ID"
xcodebuild build-for-testing -project "$IOS_DIR/Jovra.xcodeproj" -scheme Jovra "${BUILD_FLAGS[@]}" \
  -destination "$DESTINATION" -derivedDataPath "$DERIVED_DATA" -quiet

RESULT="$DERIVED_DATA/perf-smoke-$(date +%Y%m%d-%H%M%S).xcresult"
args=()
for test in "${TESTS[@]}"; do args+=("-only-testing:$test"); done
status=0
echo "==> performance tests${MINUTES:+ (recording $MINUTES min)}"
# TEST_RUNNER_ variables reach the test process without the prefix (here the app hosting JovraTests).
runner_env=()
[ -n "$MINUTES" ] && runner_env+=("TEST_RUNNER_JOVRA_PERF_RECORDING_MINUTES=$MINUTES")
env ${runner_env[@]+"${runner_env[@]}"} \
  xcodebuild test-without-building -project "$IOS_DIR/Jovra.xcodeproj" -scheme Jovra "${BUILD_FLAGS[@]}" "${args[@]}" \
  -destination "$DESTINATION" -derivedDataPath "$DERIVED_DATA" -resultBundlePath "$RESULT" -quiet || status=$?

echo "==> tests"
"$(dirname "$0")/xcresult-summary.py" "$RESULT" || status=1
echo "==> thresholds (ios/JovraTests/Performance/performance-thresholds.json)"
check=(--require "$REQUIRE")
[ -n "$JSON_OUT" ] && check+=(--json-out "$JSON_OUT")
"$(dirname "$0")/perf-check.py" "$RESULT" "${check[@]}" || status=1
echo "==> result bundle: $RESULT"
stop_leftover_test_daemon
exit $status
