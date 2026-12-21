#!/usr/bin/env python3
"""Decides whether a `release-reachability-test.sh --prove-failure` run proves the placeholder gate (W1-03).

Usage: scripts/ios/release-gate-proof-check.py <bundle.xcresult>

The proof build lets one placeholder route through. It counts as proof only when the run completed, at least
one other walk test passed (the harness works in that build), and exactly one test failed, in
ReleaseReachabilityUITests, at the generic detector ("... shows a placeholder (placeholder.…)"). A build
failure, 0 tests, a harness failure or a by-name check proves nothing about the detector.
Exit status: 0 for proof, 1 otherwise.
"""
import json
import subprocess
import sys

DETECTOR = "shows a placeholder (placeholder."
WALK_CLASS = "ReleaseReachabilityUITests"


def verdict(summary):
    """Returns (is_proof, report lines) for an xcresulttool test-results summary."""
    failures = summary.get("testFailures", [])
    passed, failed = summary.get("passedTests", 0), summary.get("failedTests", 0)
    lines = [f"proof run: {passed} passed, {failed} failed"]
    for failure in failures:
        test, text = failure.get("testIdentifierString", "?"), failure.get("failureText", "")
        kind = "placeholder detector" if DETECTOR in text and WALK_CLASS in test else "not the placeholder detector"
        lines.append(f"failure ({kind}): {test}: {text}")
    is_proof = (failed == 1 and len(failures) == 1 and passed >= 1
                and WALK_CLASS in failures[0].get("testIdentifierString", "")
                and DETECTOR in failures[0].get("failureText", ""))
    return is_proof, lines


def main():
    if len(sys.argv) != 2:
        print(__doc__.strip(), file=sys.stderr)
        return 2
    output = subprocess.run(["xcrun", "xcresulttool", "get", "test-results", "summary", "--path", sys.argv[1]],
                            check=True, capture_output=True, text=True).stdout
    is_proof, lines = verdict(json.loads(output))
    for line in lines:
        print(f"   {line}")
    return 0 if is_proof else 1


if __name__ == "__main__":
    sys.exit(main())
