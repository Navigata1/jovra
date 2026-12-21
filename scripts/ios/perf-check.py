#!/usr/bin/env python3
"""T62 performance gate over an .xcresult bundle.

Reads every T62 metric from the result bundle and compares it with the fixed thresholds in
ios/JovraTests/Performance/performance-thresholds.json (the file JovraTests reads too):

  coldLaunch               XCTApplicationLaunchMetric "Duration (AppLaunch)", mean of the measured iterations
  libraryScrollHitchRatio  the scroll-deceleration signpost metric's "Hitch Time Ratio", mean of the measured
                           iterations (recorded on a device only)
  refold, replaySeekP95,   the `perf-<metric>` JSON attachments the hosted tests keep; those tests also assert
  recordingPeakMemory,     the threshold themselves, so a breach fails them wherever they run
  recordingMemoryGrowth

Prints one PERF line per metric and the device it ran on (model and OS only: never a device identifier),
optionally writes the table as JSON, and exits 1 when a measured metric breaks its threshold or a
--require'd metric has no measurement. On a simulator XCTest records no hitch metrics, so the scroll's
hitch ratio is reported DEVICE-PENDING there (its test must still run) and gated on a device run.

Usage: scripts/ios/perf-check.py <result.xcresult> [--require m1,m2] [--json-out file]
"""
import argparse
import json
import pathlib
import statistics
import subprocess
import sys
import tempfile

ROOT = pathlib.Path(__file__).resolve().parents[2]
THRESHOLDS = ROOT / "ios/JovraTests/Performance/performance-thresholds.json"

# Which XCTest metric in which test feeds a UI metric: (test name, display-name fragments in preference order).
XCT_METRICS = {
    "coldLaunch": ("testColdLaunch", ["Duration (AppLaunch)"]),
    "libraryScrollHitchRatio": ("testScrollingTheLibraryOf200Sessions", ["Hitch Time Ratio"]),
}


# Metrics XCTest records only on a physical device. On a simulator their test still runs (and must record its
# other metrics), and the verdict is DEVICE-PENDING rather than a pass.
DEVICE_ONLY = {"libraryScrollHitchRatio"}


def xcresulttool(*args):
    return subprocess.run(["xcrun", "xcresulttool", *args], check=True, capture_output=True, text=True).stdout


def device_description(bundle):
    """Model, platform and OS of every run destination, and whether any of them is a simulator."""
    summary = json.loads(xcresulttool("get", "test-results", "summary", "--path", str(bundle)))
    devices, simulator = [], False
    for entry in summary.get("devicesAndConfigurations", []):
        device = entry.get("device", {})
        simulator |= "Simulator" in device.get("platform", "")
        devices.append(f'{device.get("modelName", "?")}, {device.get("platform", "?")} {device.get("osVersion", "?")}'
                       f' ({device.get("osBuildNumber", "?")})')
    return sorted(set(devices)), simulator


def xct_values(bundle):
    """{metric: (value, measurements, display name, unit)} for the UI metrics present in the bundle, plus the set of
    UI metrics whose test ran and recorded other metrics but not this one (the hitch ratio on a simulator)."""
    found, ran = {}, set()
    tests = json.loads(xcresulttool("get", "test-results", "metrics", "--path", str(bundle)))
    for test in tests:
        name = test.get("testIdentifier", "")
        for metric, (test_name, fragments) in XCT_METRICS.items():
            if f"/{test_name}(" not in name and not name.endswith(test_name):
                continue
            candidates = [m for run in test.get("testRuns", []) for m in run.get("metrics", [])]
            if candidates:
                ran.add(metric)
            for fragment in fragments:
                match = next((m for m in candidates if fragment in m.get("displayName", "")), None)
                if match and match.get("measurements"):
                    values = [float(v) for v in match["measurements"]]
                    found[metric] = (statistics.fmean(values), values, match["displayName"], match.get("unitOfMeasurement"))
                    break
    return found, ran


def attachment_values(bundle):
    """{metric: payload} from the kept perf-<metric> JSON attachments."""
    found = {}
    with tempfile.TemporaryDirectory() as directory:
        xcresulttool("export", "attachments", "--path", str(bundle), "--output-path", directory)
        manifest = pathlib.Path(directory, "manifest.json")
        if not manifest.exists():
            return found
        for test in json.loads(manifest.read_text()):
            for item in test.get("attachments", []):
                if not item.get("suggestedHumanReadableName", "").startswith("perf-"):
                    continue
                try:
                    payload = json.loads(pathlib.Path(directory, item["exportedFileName"]).read_text())
                except (OSError, ValueError):
                    continue
                if isinstance(payload, dict) and "metric" in payload:
                    found[payload["metric"]] = payload
    return found


def admits(value, threshold):
    if value is None:
        return False
    return value <= threshold["limit"] if threshold["bound"] == "atMost" else value < threshold["limit"]


def line(metric, value, threshold, verdict):
    bound = "at most" if threshold["bound"] == "atMost" else "under"
    shown = "no value" if value is None else f"{value:.2f}"
    return f'PERF {metric} {shown} {threshold["unit"]} (limit {bound} {threshold["limit"]:g} {threshold["unit"]}) {verdict}'


def main():
    parser = argparse.ArgumentParser(description=__doc__, formatter_class=argparse.RawDescriptionHelpFormatter)
    parser.add_argument("bundles", nargs="+", type=pathlib.Path, help="one or more .xcresult bundles")
    parser.add_argument("--require", default="", help="comma-separated metrics that must have a measurement")
    parser.add_argument("--json-out", type=pathlib.Path)
    args = parser.parse_args()

    thresholds = json.loads(THRESHOLDS.read_text())["metrics"]
    required = {m for m in args.require.split(",") if m}
    unknown = required - set(thresholds)
    if unknown:
        parser.error(f"unknown metric(s): {', '.join(sorted(unknown))}")

    devices, xct, ran, attached, simulator = set(), {}, set(), {}, False
    for bundle in args.bundles:
        if not bundle.exists():
            print(f"perf-check: no result bundle at {bundle}", file=sys.stderr)
            return 1
        described, on_simulator = device_description(bundle)
        devices.update(described)
        simulator |= on_simulator
        values, recorded = xct_values(bundle)
        xct.update(values)
        ran |= recorded
        attached.update(attachment_values(bundle))

    print("Device: " + ("; ".join(sorted(devices)) or "unknown"))
    rows, failed = [], False
    for metric, threshold in thresholds.items():
        row = {"metric": metric, "limit": threshold["limit"], "unit": threshold["unit"], "bound": threshold["bound"]}
        if metric in xct:
            value, values, name, unit = xct[metric]
            row.update(value=value, measurements=values, source=name, sourceUnit=unit)
        elif metric in attached:
            payload = attached[metric]
            row.update(value=payload.get("value"), source="attachment perf-" + metric,
                       details={k: v for k, v in payload.items() if k not in ("line", "metric", "value")})
        else:
            row["value"] = None
        if row.get("source") is None and metric in DEVICE_ONLY and metric in ran and simulator:
            # XCTest reports hitch metrics only on a device: the scroll ran, the ratio waits for the device gate.
            row["verdict"] = "DEVICE-PENDING"
        elif row.get("source") is None:
            row["verdict"] = "MISSING" if metric in required else "NOT RUN"
        else:
            row["verdict"] = "PASS" if admits(row["value"], threshold) else "FAIL"
        failed |= row["verdict"] in ("FAIL", "MISSING")
        print(line(metric, row["value"], threshold, row["verdict"]))
        rows.append(row)

    if args.json_out:
        args.json_out.parent.mkdir(parents=True, exist_ok=True)
        args.json_out.write_text(json.dumps({"devices": sorted(devices), "metrics": rows}, indent=2) + "\n")
    return 1 if failed else 0


if __name__ == "__main__":
    sys.exit(main())
