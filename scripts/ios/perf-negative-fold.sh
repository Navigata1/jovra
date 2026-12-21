#!/usr/bin/env bash
# T62 seeded negative run: puts a 200 ms sleep inside ScoringEngine.fold itself, runs the refold performance test
# and expects it to FAIL, then restores the source byte for byte (also on interrupt). Exits 0 only when the seeded
# run failed on the refold threshold, i.e. when the gate is shown to catch a regression in the real fold.
#
# Environment: SIMULATOR_ID (your own simulator), DERIVED_DATA (inside your worktree).
set -euo pipefail
source "$(dirname "$0")/common.sh"

FOLD="$IOS_DIR/Packages/JovraCore/Sources/JovraCore/Scoring/ScoringEngine.swift"
SIGNATURE='    public static func fold(_ input: ScoringInput, mode: SessionMatchResolutionMode? = nil) throws -> MatchTimeline {'
BACKUP="$(mktemp)"
cp "$FOLD" "$BACKUP"
restore() { cp "$BACKUP" "$FOLD"; cmp -s "$BACKUP" "$FOLD" && rm -f "$BACKUP"; }
trap restore EXIT
grep -qxF "$SIGNATURE" "$FOLD" || { echo "ScoringEngine.fold's signature changed; update $0" >&2; exit 2; }
python3 - "$FOLD" "$SIGNATURE" <<'PY'
import pathlib, sys
path, signature = pathlib.Path(sys.argv[1]), sys.argv[2]
seeded = signature + "\n        Thread.sleep(forTimeInterval: 0.2) // T62 seeded negative run: never commit"
path.write_text(path.read_text().replace(signature, seeded, 1))
PY
echo "==> seeded: 200 ms sleep at the top of ScoringEngine.fold"

"$(dirname "$0")/generate.sh"
boot_simulator
RESULT="$DERIVED_DATA/perf-negative-fold-$(date +%Y%m%d-%H%M%S).xcresult"
status=0
xcodebuild test -project "$IOS_DIR/Jovra.xcodeproj" -scheme Jovra \
  -only-testing:JovraTests/RefoldPerformanceTests \
  -destination "$DESTINATION" -derivedDataPath "$DERIVED_DATA" -resultBundlePath "$RESULT" -quiet || status=$?
"$(dirname "$0")/xcresult-summary.py" "$RESULT" || true
verdicts="$("$(dirname "$0")/perf-check.py" "$RESULT" --require refold || true)"
echo "$verdicts"
restore
trap - EXIT
stop_leftover_test_daemon
if [ "$status" -ne 0 ] && grep -q '^PERF refold .* FAIL$' <<<"$verdicts"; then
  echo "==> negative control OK: the seeded fold failed the refold threshold (source restored)"
  exit 0
fi
echo "==> negative control FAILED: the seeded 200 ms sleep did not fail the refold test" >&2
exit 1
