#!/usr/bin/env bash
# Release route gate (W1-03): builds the app in the Release configuration and runs
# JovraUITests/ReleaseReachabilityUITests, which walks every reachable control and fails on any
# placeholder.ticket or placeholder.comingLater identifier. (In a Debug build that class skips itself.)
#
# Usage: SIMULATOR_ID=<your simulator> DERIVED_DATA=<inside your worktree> scripts/ios/release-reachability-test.sh [--prove-failure]
#   --prove-failure  builds Release with the JOVRA_RELEASE_GATE_PROOF condition, which lets one placeholder
#                    entry (Profile › Racket Vault) through. The walk must then fail; the script exits 0 only
#                    if it did, and 1 if the walk passed (the gate would not have caught a leak).
# Screenshots are exported to evidence/ios/<ticket>/ like scripts/ios/ui-test.sh.
set -euo pipefail
source "$(dirname "$0")/common.sh"

PROVE=0
case "${1:-}" in
  --prove-failure) PROVE=1 ;;
  "") ;;
  *) echo "unknown option $1" >&2; exit 2 ;;
esac

TICKET="${TICKET:-$(git -C "$ROOT" rev-parse --abbrev-ref HEAD | sed -E 's#^ticket/##; s#^t([0-9]+-)#\1#')}"
STAMP="$(date +%Y%m%d-%H%M%S)"
RESULT="$DERIVED_DATA/release-reachability-$([ $PROVE = 1 ] && echo proof- || true)$STAMP.xcresult"
CONDITIONS=()
# The proof build gets its own products folder, so a later ordinary run never reuses a leaking binary.
PRODUCTS="$DERIVED_DATA/release-gate"
if [ $PROVE = 1 ]; then
  CONDITIONS=(SWIFT_ACTIVE_COMPILATION_CONDITIONS=JOVRA_RELEASE_GATE_PROOF)
  PRODUCTS="$DERIVED_DATA/release-gate-proof"
fi

"$(dirname "$0")/generate.sh"
boot_simulator

echo "==> Release build + ReleaseReachabilityUITests on $SIMULATOR_ID$([ $PROVE = 1 ] && echo ' (proof build: one placeholder forced visible)' || true)"
status=0
xcodebuild test \
  -project "$IOS_DIR/Jovra.xcodeproj" \
  -scheme Jovra \
  -configuration Release \
  -only-testing:JovraUITests/ReleaseReachabilityUITests \
  -destination "$DESTINATION" \
  -derivedDataPath "$DERIVED_DATA" \
  -resultBundlePath "$RESULT" \
  SYMROOT="$PRODUCTS" \
  ${CONDITIONS[@]+"${CONDITIONS[@]}"} \
  -quiet || status=$?

echo "==> Summary"
summary_status=0
summary="$("$(dirname "$0")/xcresult-summary.py" "$RESULT" 2>&1)" || summary_status=$?
echo "$summary"
if [ -d "$RESULT" ]; then
  export_dir="$(mktemp -d)"
  xcrun xcresulttool export attachments --path "$RESULT" --output-path "$export_dir" >/dev/null
  mkdir -p "$ROOT/evidence/ios/$TICKET"
  python3 - "$export_dir" "$ROOT/evidence/ios/$TICKET" "$([ $PROVE = 1 ] && echo proof- || true)" <<'PY'
import json, pathlib, re, shutil, sys
src, dst, prefix = pathlib.Path(sys.argv[1]), pathlib.Path(sys.argv[2]), sys.argv[3]
for test in json.loads((src / "manifest.json").read_text()):
    for item in test.get("attachments", []):
        match = re.match(r"([a-z0-9]+(?:-[a-z0-9]+)*)_\d+_", item.get("suggestedHumanReadableName", ""))
        if match and item.get("exportedFileName", "").lower().endswith(".png"):
            target = dst / f"{prefix}{match.group(1)}.png"
            shutil.copyfile(src / item["exportedFileName"], target)
            print(f"   {target}")
PY
  rm -rf "$export_dir"
fi
stop_leftover_test_daemon

if [ $PROVE = 1 ]; then
  # Only a test failure counts as proof; a build failure proves nothing.
  if [ $status -ne 0 ] && echo "$summary" | grep -Eq '^Total: [0-9]+ passed, [1-9][0-9]* failed'; then
    echo "==> Proof OK: with one placeholder forced visible, the Release walk failed as it must."
    exit 0
  fi
  echo "==> Proof FAILED: the walk passed although a placeholder entry was visible." >&2
  exit 1
fi
[ $summary_status -eq 0 ] || status=1
exit $status
