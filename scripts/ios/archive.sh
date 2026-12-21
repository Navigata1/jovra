#!/usr/bin/env bash
# Archive, export and validate the iPhone app for App Store Connect (T63). Never uploads.
#
# Usage: scripts/ios/archive.sh [--output <dir>] [--build-number <n>]
#
# Where it writes: <dir>/jovra-archive/ with --output, otherwise $IDC_BUILD_ROOT/jovra-archive/ (set by the
# build-storage wrapper; see docs/DEVELOPING.md). With neither it stops and creates nothing. Each run gets its own
# folder <MARKETING_VERSION>-<build number>/ holding Jovra.xcarchive, export/ (signed runs), the logs and
# build-info.json; DerivedData is shared at jovra-archive/DerivedData (or $DERIVED_DATA).
#
# What it does:
#   1. checks free space on the output volume (at least $JOVRA_ARCHIVE_MIN_FREE_GB, a whole number,
#      default 8 GB) and prints it;
#   2. generates the project and renders or verifies the synthetic sample media (render.py --check --set sample),
#      because the Release build's sample-media phase refuses to skip it;
#   3. runs xcodebuild archive (Release, generic iOS) with CURRENT_PROJECT_VERSION set to the build number:
#      --build-number, or by default the UTC time as YYYYMMDDHHMMSS, which only grows. MARKETING_VERSION is the
#      project's (ios/project.yml);
#   4. checks the archive: both versions, an iphoneos arm64 app, the bundled sample media, and (W1-02) no
#      HealthKit, JOVRA Room or Studio declaration, no fixture camera clip and no Studio sample records;
#   5. with a team, exports it with scripts/ios/ExportOptions-AppStore.plist (app-store-connect, destination
#      export) and, only when App Store Connect API credentials are in the environment, runs
#      xcrun altool --validate-app on the .ipa;
#   6. prints the output paths and the free space again.
#
# Signing: DEVELOPMENT_TEAM comes from ios/Config/Signing.xcconfig (git-ignored; copy Signing.example.xcconfig).
# Without that file it is an unsigned archive build check only (CODE_SIGNING_ALLOWED=NO): nothing is exported or
# validated. A file that holds the placeholder or a malformed team is an error, never a silent unsigned run.
#
# Validation credentials (all optional; both of the first two, or neither):
#   APP_STORE_CONNECT_API_KEY_ID, APP_STORE_CONNECT_API_ISSUER_ID   an App Store Connect API key
#   APP_STORE_CONNECT_API_KEY_PATH                                  its AuthKey_<id>.p8 file, if altool cannot find it
set -euo pipefail

ROOT="${JOVRA_ROOT:-$(cd "$(dirname "${BASH_SOURCE[0]}")/../.." && pwd)}"
SIGNING="${JOVRA_SIGNING_XCCONFIG:-$ROOT/ios/Config/Signing.xcconfig}"
EXPORT_OPTIONS="$ROOT/scripts/ios/ExportOptions-AppStore.plist"
MIN_FREE_GB="${JOVRA_ARCHIVE_MIN_FREE_GB:-8}"
# App Store Connect accepts one to three period-separated integers as a build number (CFBundleVersion).
BUILD_NUMBER_PATTERN='^[0-9]+(\.[0-9]+){0,2}$'
TEAM_PATTERN='^[A-Z0-9]{10}$'

usage() { awk 'NR > 1 && /^#/ { sub(/^# ?/, ""); print; next } NR > 1 { exit }' "${BASH_SOURCE[0]}"; }
die() { echo "error: $*" >&2; exit 1; }
say() { echo "==> $*"; }

OUTPUT=""
BUILD_NUMBER=""
BUILD_NUMBER_GIVEN=0
while [ $# -gt 0 ]; do
  case "$1" in
    --output) [ $# -ge 2 ] || die "--output needs a directory"; OUTPUT="$2"; shift 2 ;;
    --output=*) OUTPUT="${1#*=}"; shift ;;
    --build-number) [ $# -ge 2 ] || die "--build-number needs a value"; BUILD_NUMBER="$2"; BUILD_NUMBER_GIVEN=1; shift 2 ;;
    --build-number=*) BUILD_NUMBER="${1#*=}"; BUILD_NUMBER_GIVEN=1; shift ;;
    -h | --help) usage; exit 0 ;;
    *) die "unknown argument '$1' (see --help)" ;;
  esac
done

# The floor feeds shell arithmetic inside an `if`, where `set -e` does not stop a broken expression:
# anything but a whole number of GB would skip the check and archive anyway, so refuse it up front.
[[ "$MIN_FREE_GB" =~ ^[0-9]{1,9}$ ]] ||
  die "JOVRA_ARCHIVE_MIN_FREE_GB='$MIN_FREE_GB' is not a whole number of GB (for example 8). Nothing was built."
MIN_FREE_GB=$((10#$MIN_FREE_GB))

# Output location: never a fallback the caller did not choose.
if [ -n "$OUTPUT" ]; then
  BASE="$OUTPUT/jovra-archive"
elif [ -n "${IDC_BUILD_ROOT:-}" ]; then
  BASE="$IDC_BUILD_ROOT/jovra-archive"
else
  die "no output location: pass --output <dir>, or run under the build-storage wrapper that sets IDC_BUILD_ROOT. Nothing was created."
fi
case "$BASE" in /*) ;; *) BASE="$PWD/$BASE" ;; esac

if [ "$BUILD_NUMBER_GIVEN" -eq 0 ]; then
  BUILD_NUMBER="$(date -u +%Y%m%d%H%M%S)"
fi
[[ "$BUILD_NUMBER" =~ $BUILD_NUMBER_PATTERN ]] ||
  die "build number '$BUILD_NUMBER' is not one to three period-separated integers (App Store Connect refuses it)"

KEY_ID="${APP_STORE_CONNECT_API_KEY_ID:-}"
ISSUER_ID="${APP_STORE_CONNECT_API_ISSUER_ID:-}"
if [ -n "$KEY_ID" ] && [ -z "$ISSUER_ID" ]; then die "APP_STORE_CONNECT_API_KEY_ID is set without APP_STORE_CONNECT_API_ISSUER_ID"; fi
if [ -z "$KEY_ID" ] && [ -n "$ISSUER_ID" ]; then die "APP_STORE_CONNECT_API_ISSUER_ID is set without APP_STORE_CONNECT_API_KEY_ID"; fi
HAVE_CREDENTIALS=0
[ -n "$KEY_ID" ] && HAVE_CREDENTIALS=1

MARKETING_VERSION="$(python3 - "$ROOT/ios/project.yml" <<'PY'
import re, sys
match = re.search(r'^\s*MARKETING_VERSION:\s*"?([0-9]+(?:\.[0-9]+){0,2})"?\s*$', open(sys.argv[1], encoding="utf-8").read(), re.M)
print(match.group(1) if match else "")
PY
)"
[ -n "$MARKETING_VERSION" ] || die "ios/project.yml has no MARKETING_VERSION of the form 1, 1.2 or 1.2.3"

TEAM=""
SIGNED=0
if [ -e "$SIGNING" ]; then
  TEAM="$(sed -e 's://.*$::' "$SIGNING" |
    sed -nE 's/^[[:space:]]*DEVELOPMENT_TEAM[[:space:]]*=[[:space:]]*([^[:space:]]*)[[:space:]]*$/\1/p' | tail -n 1)"
  [[ "$TEAM" =~ $TEAM_PATTERN ]] ||
    die "${SIGNING#"$ROOT"/} does not set DEVELOPMENT_TEAM to a 10-character Team ID (placeholder, empty or malformed). Fill it in, or move the file aside for an unsigned archive build check."
  SIGNED=1
fi
# Keeps the team id out of anything printed (logs get pasted into public pull requests).
redact() { if [ -n "$TEAM" ]; then sed "s/$TEAM/<team>/g"; else cat; fi; }

RUN="$BASE/$MARKETING_VERSION-$BUILD_NUMBER"
ARCHIVE="$RUN/Jovra.xcarchive"
EXPORT_DIR="$RUN/export"
IPA="$EXPORT_DIR/Jovra.ipa"
DERIVED="${DERIVED_DATA:-$BASE/DerivedData}"
case "$DERIVED" in /*) ;; *) DERIVED="$PWD/$DERIVED" ;; esac
[ -e "$RUN" ] && die "$RUN already exists; pass another --build-number or move it aside"

existing_ancestor() { local path="$1"; while [ ! -e "$path" ]; do path="$(dirname "$path")"; done; echo "$path"; }
available_kb() { df -Pk "$(existing_ancestor "$1")" | awk 'NR == 2 { print $4 }'; }
describe_space() {
  df -Pk "$(existing_ancestor "$1")" | awk -v path="$1" 'NR == 2 {
    printf "%s: %.1f GB free of %.1f GB (volume %s)\n", path, $4 / 1048576, $2 / 1048576, $6 }'
}
report_space() {
  say "free space $1: $(describe_space "$BASE")"
  local system="/"
  [ -d /System/Volumes/Data ] && system="/System/Volumes/Data"
  if [ "$(df -Pk "$system" | awk 'NR == 2 { print $6 }')" != "$(df -Pk "$(existing_ancestor "$BASE")" | awk 'NR == 2 { print $6 }')" ]; then
    say "free space $1 (system data volume): $(describe_space "$system")"
  fi
}

report_space before
if [ "$(available_kb "$BASE")" -lt $((MIN_FREE_GB * 1048576)) ]; then
  die "not enough free space for an archive at $BASE (needs at least $MIN_FREE_GB GB free; JOVRA_ARCHIVE_MIN_FREE_GB changes the floor). Nothing was built."
fi

say "JOVRA $MARKETING_VERSION ($BUILD_NUMBER), $([ "$SIGNED" -eq 1 ] && echo "signed with the team from ${SIGNING#"$ROOT"/}" || echo "unsigned")"
say "archive:      $ARCHIVE"
say "derived data: $DERIVED"
mkdir -p "$RUN"

# Runs a step with its output in $RUN/<log>; on failure shows the end of the log and stops.
run_logged() {
  local log="$RUN/$1" what="$2"
  shift 2
  say "$what (log: $log)"
  if ! "$@" >"$log" 2>&1; then
    tail -n 30 "$log" | redact >&2
    die "$what failed; see $log"
  fi
}

run_logged generate.log "generating the Xcode project" "$ROOT/scripts/ios/generate.sh"
say "rendering or verifying the synthetic sample media (Release builds never skip it)"
if ! python3 "$ROOT/scripts/media/render.py" --check --set sample >"$RUN/render.log" 2>&1; then
  tail -n 20 "$RUN/render.log" >&2
  die "the sample media could not be rendered or does not match its committed ground truth; see $RUN/render.log"
fi

ARCHIVE_ARGS=(archive -project "$ROOT/ios/Jovra.xcodeproj" -scheme Jovra -configuration Release
  -destination generic/platform=iOS -archivePath "$ARCHIVE" -derivedDataPath "$DERIVED"
  "CURRENT_PROJECT_VERSION=$BUILD_NUMBER")
if [ "$SIGNED" -eq 1 ]; then
  # The target's ad-hoc identity ("-", for unsigned simulator builds) is replaced for this archive only.
  ARCHIVE_ARGS+=(-allowProvisioningUpdates "DEVELOPMENT_TEAM=$TEAM" CODE_SIGN_STYLE=Automatic "CODE_SIGN_IDENTITY=Apple Development")
else
  ARCHIVE_ARGS+=(CODE_SIGNING_ALLOWED=NO)
fi
run_logged archive.log "xcodebuild archive" xcodebuild "${ARCHIVE_ARGS[@]}"

say "checking the archive"
python3 - "$ARCHIVE" "$MARKETING_VERSION" "$BUILD_NUMBER" "$SIGNED" <<'PY' || die "the archive at $ARCHIVE is not the build that was asked for"
import json, plistlib, struct, sys
from pathlib import Path

archive, marketing, build, signed = Path(sys.argv[1]), sys.argv[2], sys.argv[3], sys.argv[4] == "1"
problems = []

def load(path):
    try:
        return plistlib.loads(path.read_bytes())
    except (OSError, plistlib.InvalidFileException) as error:
        problems.append(f"cannot read {path}: {error}")
        return {}

props = load(archive / "Info.plist").get("ApplicationProperties", {})
app = archive / "Products" / props.get("ApplicationPath", "Applications/Jovra.app")
info = load(app / "Info.plist")
for where, values in (("archive", props), ("app", info)):
    if values.get("CFBundleShortVersionString") != marketing:
        problems.append(f"{where} CFBundleShortVersionString is {values.get('CFBundleShortVersionString')!r}, the project says {marketing!r}")
    if values.get("CFBundleVersion") != build:
        problems.append(f"{where} CFBundleVersion is {values.get('CFBundleVersion')!r}, expected the build number {build!r}")
if info.get("DTPlatformName") != "iphoneos":
    problems.append(f"the app is built for {info.get('DTPlatformName')!r}, not iphoneos")
executable = info.get("CFBundleExecutable")
if executable:
    head = (app / executable).read_bytes()[:8] if (app / executable).is_file() else b""
    # A thin 64-bit Mach-O (magic 0xfeedfacf, little-endian) whose CPU type is ARM64 (0x0100000c).
    if len(head) < 8 or struct.unpack("<II", head) != (0xFEEDFACF, 0x0100000C):
        problems.append(f"{executable} is not a thin arm64 Mach-O executable")
try:
    status = json.loads((app / "SampleMedia" / "bundle-status.json").read_text(encoding="utf-8"))
except (OSError, ValueError):
    status = {}
if status.get("status") != "bundled":
    problems.append(f"SampleMedia/bundle-status.json says {status.get('status')!r}, not 'bundled' (the demo would have no video)")
if signed and not (app / "embedded.mobileprovision").is_file():
    problems.append("a signed archive has no embedded.mobileprovision")
# W1-02: v1 declares and carries only what it ships. No HealthKit (T59), no JOVRA Room or Studio key, no
# simulator fixture camera clip and no Studio sample records.
for key in ("NSHealthUpdateUsageDescription", "NSHealthShareUsageDescription", "NSLocalNetworkUsageDescription",
            "NSBonjourServices", "JovraStudioEnvironment"):
    if key in info:
        problems.append(f"Info.plist declares {key}, which v1 does not ship")
for task in info.get("BGTaskSchedulerPermittedIdentifiers", []):
    if "studio" in task:
        problems.append(f"BGTaskSchedulerPermittedIdentifiers permits {task}, which v1 does not ship")
for path in sorted(app.rglob("*")):
    relative = path.relative_to(app)
    if path.name.startswith("fixture-camera") or relative.parts[0] == "StudioSample":
        problems.append(f"{relative} is bundled; test fixtures and the Studio sample stay out of the shipped app")
if problems:
    for problem in problems:
        print(f"archive check: {problem}", file=sys.stderr)
    sys.exit(1)
print(f"    {info.get('CFBundleIdentifier')} {marketing} ({build}), {info.get('DTPlatformName')}, "
      f"minimum iOS {info.get('MinimumOSVersion')}, sample media {status.get('files')} files bundled")
PY

EXPORTED=false
VALIDATED=false
if [ "$SIGNED" -eq 1 ]; then
  python3 - "$EXPORT_OPTIONS" "$RUN/ExportOptions.plist" "$TEAM" <<'PY'
import plistlib, sys
options = plistlib.loads(open(sys.argv[1], "rb").read())
options["teamID"] = sys.argv[3]
open(sys.argv[2], "wb").write(plistlib.dumps(options))
PY
  run_logged export.log "xcodebuild -exportArchive (app-store-connect, destination export)" \
    xcodebuild -exportArchive -archivePath "$ARCHIVE" -exportPath "$EXPORT_DIR" \
    -exportOptionsPlist "$RUN/ExportOptions.plist" -allowProvisioningUpdates
  [ -f "$IPA" ] || die "the export finished without $IPA; see $RUN/export.log"
  EXPORTED=true
  if [ "$HAVE_CREDENTIALS" -eq 1 ]; then
    VALIDATE_ARGS=(altool --validate-app "$IPA" --api-key "$KEY_ID" --api-issuer "$ISSUER_ID")
    if [ -n "${APP_STORE_CONNECT_API_KEY_PATH:-}" ]; then
      VALIDATE_ARGS+=(--p8-file-path "$APP_STORE_CONNECT_API_KEY_PATH")
    fi
    run_logged validate.log "xcrun altool --validate-app (App Store Connect checks; nothing is uploaded)" \
      xcrun "${VALIDATE_ARGS[@]}"
    VALIDATED=true
  fi
fi

python3 - "$RUN/build-info.json" "$ROOT" "$MARKETING_VERSION" "$BUILD_NUMBER" "$SIGNED" "$EXPORTED" "$VALIDATED" "$(xcodebuild -version 2>/dev/null | head -n 1)" <<'PY'
import datetime, json, subprocess, sys
path, root, marketing, build, signed, exported, validated, xcode = sys.argv[1:]
def git(*args):
    result = subprocess.run(["git", "-C", root, *args], capture_output=True, text=True)
    return result.stdout.strip() if result.returncode == 0 else None
info = {"marketingVersion": marketing, "buildNumber": build, "signed": signed == "1", "exported": exported == "true",
        "validated": validated == "true", "commit": git("rev-parse", "HEAD") or "unknown",
        "uncommittedChanges": bool(git("status", "--porcelain", "--untracked-files=no")), "xcode": xcode or "unknown",
        "createdUTC": datetime.datetime.now(datetime.timezone.utc).strftime("%Y-%m-%dT%H:%M:%SZ")}
open(path, "w", encoding="utf-8").write(json.dumps(info, indent=2) + "\n")
if info["uncommittedChanges"]:
    print("warning: the working tree has uncommitted changes; build-info.json records it")
PY

echo
if [ "$SIGNED" -eq 0 ]; then
  say "unsigned archive build check only: no ios/Config/Signing.xcconfig, so it was built with CODE_SIGNING_ALLOWED=NO."
  say "not exported and not validated: an unsigned archive cannot be installed, exported or sent to App Store Connect."
  if [ "$HAVE_CREDENTIALS" -eq 1 ]; then
    say "the App Store Connect credentials in the environment were not used (validation needs a signed export)."
  fi
else
  say "exported: $IPA"
  if [ "$VALIDATED" = true ]; then
    say "validated: xcrun altool --validate-app reported no errors (log: $RUN/validate.log). Nothing was uploaded."
  else
    say "not validated: set APP_STORE_CONNECT_API_KEY_ID and APP_STORE_CONNECT_API_ISSUER_ID (and APP_STORE_CONNECT_API_KEY_PATH if needed) to run xcrun altool --validate-app."
  fi
fi
say "archive:    $ARCHIVE"
say "build info: $RUN/build-info.json"
say "logs:       $RUN/*.log"
report_space after
