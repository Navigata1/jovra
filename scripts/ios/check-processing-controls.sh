#!/usr/bin/env bash
# Compile the app's own launch parser in both configurations.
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

let debug = CommandLine.arguments.last == "debug"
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
print(debug ? "Debug processing controls verified" : "Release ignored processing controls")
SWIFT
source_file=ios/Jovra/Platform/LaunchConfiguration/LaunchConfiguration.swift
xcrun swiftc -D DEBUG "$source_file" "$tmp/main.swift" -o "$tmp/debug"
"$tmp/debug" debug
xcrun swiftc -O "$source_file" "$tmp/main.swift" -o "$tmp/release"
"$tmp/release" release
