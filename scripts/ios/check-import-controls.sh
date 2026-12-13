#!/usr/bin/env bash
# Exercise the app's actual argument parser both with and without DEBUG.
set -euo pipefail
cd "$(dirname "$0")/../.."
tmp="$(mktemp -d)"
trap 'rm -rf "$tmp"' EXIT
cat > "$tmp/main.swift" <<'SWIFT'
import Foundation

func check(_ condition: Bool, _ message: String) {
    if !condition {
        print("FAIL: \(message)")
        exit(1)
    }
}

let inputs = ["Jovra", "-importSelection", "/tmp/first.mov|cloud:/tmp/second.mov",
              "-importStall", "YES", "-appearance", "dark"]
let parsed = LaunchConfiguration(arguments: inputs)
check(parsed.appearance == .dark, "ordinary arguments must still parse")
if CommandLine.arguments.last == "debug" {
    check(parsed.importSelection == ["/tmp/first.mov", "cloud:/tmp/second.mov"], "missing picker fixtures")
    check(parsed.importStall, "missing simulated interruption")
    let roundTrip = LaunchConfiguration(arguments: parsed.arguments)
    check(roundTrip.importSelection == parsed.importSelection, "Debug lost the picker fixtures")
    check(roundTrip.importStall, "Debug lost the simulated interruption")
    print("Debug accepts both import controls")
} else {
    check(CommandLine.arguments.last == "release", "unknown test mode")
    check(parsed.importSelection.isEmpty, "Release accepted a simulated selection")
    check(!parsed.importStall, "Release accepted a simulated interruption")
    check(parsed.arguments == ["-appearance", "dark"], "Release emitted test arguments")
    var injected = parsed
    injected.importSelection = ["/tmp/injected.mov"]
    injected.importStall = true
    check(injected.arguments == ["-appearance", "dark"], "Release serialized injected controls")
    print("Release ignores both import controls")
}
SWIFT
source_file=ios/Jovra/Platform/LaunchConfiguration/LaunchConfiguration.swift
xcrun swiftc -D DEBUG "$source_file" "$tmp/main.swift" -o "$tmp/debug"
"$tmp/debug" debug
xcrun swiftc -O "$source_file" "$tmp/main.swift" -o "$tmp/release"
"$tmp/release" release
