#!/usr/bin/env bash
# Compile the app's own launch parser in Debug, in Release, and in the Release-gate test build (Release with
# JOVRA_UI_TEST_HOOKS, scripts/ios/release-reachability-test.sh). Debug and the test build parse the UI-test
# launch keys; the shipped Release build ignores them, and only Debug parses the processing controls.
set -euo pipefail
cd "$(dirname "$0")/../.."
tmp="$(mktemp -d)"
trap 'rm -rf "$tmp"' EXIT
cat > "$tmp/main.swift" <<'SWIFT'
import Foundation

func check(_ condition: Bool, _ failure: String) {
    guard condition else {
        print("FAIL: \(failure)")
        exit(1)
    }
}

let mode = CommandLine.arguments.last ?? ""
let debug = mode == "debug"
let hooks = mode != "release"
for key in ["-processingAnalyzer", "-processingDevice"] {
    let parsed = LaunchConfiguration(arguments: ["Jovra", key, "-appearance", "light"])
    check(parsed.appearance == .light, "lost the next argument")
    check(parsed.problems == (debug ? ["\(key): missing value"] : []),
          "unexpected diagnostic for missing \(key) value")
}
for analyzer in LaunchConfiguration.ProcessingAnalyzer.allCases {
    for device in LaunchConfiguration.ProcessingDevice.allCases {
        let arguments = ["-processingAnalyzer", analyzer.rawValue, "-processingDevice", device.rawValue]
        let parsed = LaunchConfiguration(arguments: ["Jovra"] + arguments + ["-appearance", "dark"])
        check(parsed.appearance == .dark, "lost an ordinary argument")
        if debug {
            check(parsed.processingAnalyzer == analyzer, "missing Debug analyzer")
            check(parsed.processingDevice == device, "missing Debug device state")
            check(parsed.arguments == ["-appearance", "dark"] + arguments, "Debug round trip changed")
        } else {
            check(parsed.processingAnalyzer == nil, "Release accepted analyzer \(analyzer.rawValue)")
            check(parsed.processingDevice == nil, "Release accepted simulated device conditions")
            var injected = parsed
            injected.processingAnalyzer = analyzer
            injected.processingDevice = device
            check(injected.arguments == ["-appearance", "dark"], "Release emitted fixture controls")
        }
    }
}
print(debug ? "Debug processing controls verified" : "\(mode): processing controls ignored")

// W1-02: the UI-test launch keys. Each pair is parsed (Debug, Release-gate test build) or ignored (Release),
// and an ignored key never swallows the argument after it.
let hookArguments: [[String]] = [
    ["-demo", "sample"], ["-fixtureCamera", "baseline-rally"], ["-permissions", "camera=denied"],
    ["-archiveState", "connected"], ["-startRoute", "insights"], ["-library", "fresh"],
    ["-recordFixtureSession", "10"], ["-profile", "onboarded"], ["-appleSignIn", "succeeded"],
]
check(LaunchConfiguration.parsesTestHooks == hooks, "parsesTestHooks is \(LaunchConfiguration.parsesTestHooks) in \(mode)")
for pair in hookArguments {
    let parsed = LaunchConfiguration(arguments: ["Jovra"] + pair + ["-appearance", "dark"])
    check(parsed.appearance == .dark, "\(pair[0]) lost the next argument")
    check(parsed.problems.isEmpty, "\(pair[0]) reported \(parsed.problems)")
    check(parsed.arguments == ["-appearance", "dark"] + (hooks ? pair : []),
          "\(pair[0]) in \(mode) serialized as \(parsed.arguments)")
}
let all = LaunchConfiguration(arguments: ["Jovra"] + hookArguments.flatMap { $0 })
check((all.demo == .sample) == hooks, "-demo in \(mode)")
check((all.fixtureCamera == "baseline-rally") == hooks, "-fixtureCamera in \(mode)")
check((all.permissions == [.camera: .denied]) == hooks, "-permissions in \(mode)")
check((all.archiveState == .connected) == hooks, "-archiveState in \(mode)")
check((all.startRoute == "insights") == hooks, "-startRoute in \(mode)")
check((all.library == .fresh) == hooks, "-library in \(mode)")
check((all.recordFixtureSessionSeconds == 10) == hooks, "-recordFixtureSession in \(mode)")
check((all.profile == .onboarded) == hooks, "-profile in \(mode)")
check((all.appleSignIn == .succeeded) == hooks, "-appleSignIn in \(mode)")
if !hooks {
    check(all == LaunchConfiguration(), "Release kept a test hook: \(all.arguments)")
    var injected = LaunchConfiguration()
    injected.demo = .sample
    injected.library = .fresh
    injected.profile = .onboarded
    check(injected.arguments.isEmpty, "Release emitted test hooks \(injected.arguments)")
}
print(hooks ? "\(mode): UI-test launch keys parsed" : "release: UI-test launch keys ignored")
SWIFT
source_file=ios/Jovra/Platform/LaunchConfiguration/LaunchConfiguration.swift
xcrun swiftc -D DEBUG "$source_file" "$tmp/main.swift" -o "$tmp/debug"
"$tmp/debug" debug
xcrun swiftc -O "$source_file" "$tmp/main.swift" -o "$tmp/release"
"$tmp/release" release
xcrun swiftc -O -D JOVRA_UI_TEST_HOOKS "$source_file" "$tmp/main.swift" -o "$tmp/hooks"
"$tmp/hooks" hooks
