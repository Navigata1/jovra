#!/usr/bin/env python3
"""Fail when the built JOVRA app lacks an honest privacy manifest (W1-01, T63).

    python3 scripts/ci/check_privacy_manifest.py --app <path/to/Jovra.app> [--repo <repository root>]

Checks, each of which fails the run:

1. `PrivacyInfo.xcprivacy` sits at the root of the built .app and is a property list.
2. It declares no tracking, no tracking domains and only well-formed collected data types, and every
   `NSPrivacyAccessedAPITypes` entry names a known category with reasons Apple allows for that category
   (third-party-SDK-only reasons are refused for the app).
3. Every required-reason API found in the sources compiled into the app (ios/Jovra plus the local packages
   the Jovra target links, followed through their Package.swift dependencies) has its category declared.
   Comments and string literals are ignored.
4. Every required-reason API found in the app's own Mach-O files (undefined symbols and Objective-C
   selectors) has its category declared. A framework or app extension inside the app that uses one needs
   its own manifest (Apple: the bundle that includes an executable or dynamic library reports what it uses).
   A hosted test bundle, its dSYM and Xcode's testing frameworks, which `xcodebuild test` puts in the app but
   an archive never ships, are skipped and listed. In such a test build, a local package that Xcode made a dynamic
   `*_PackageProduct.framework` (because the tests link it too) is counted as app code, as in an archive.
5. No category is declared without evidence in the sources or the binary.

The category lists and reasons follow Apple's "Describing use of required reason API" and
`NSPrivacyAccessedAPITypeReasons` (checked 2026-12-20). Python standard library and `nm` (Xcode) only.
"""
from __future__ import annotations

import argparse
import os
import pathlib
import plistlib
import re
import subprocess
import sys
from typing import Callable, Iterable

MANIFEST = "PrivacyInfo.xcprivacy"
PREFIX = "NSPrivacyAccessedAPICategory"

# Reasons an app may declare, by category. Reasons only a third-party SDK may declare are listed separately.
REASONS = {
    "FileTimestamp": {"DDA9.1", "C617.1", "3B52.1"},
    "SystemBootTime": {"35F9.1", "8FFB.1", "3D61.1"},
    "DiskSpace": {"85F4.1", "E174.1", "7D9E.1", "B728.1"},
    "ActiveKeyboards": {"3EC4.1", "54BD.1"},
    "UserDefaults": {"CA92.1", "1C8F.1", "AC6B.1"},
}
SDK_ONLY_REASONS = {"FileTimestamp": {"0A2A.1"}, "UserDefaults": {"C56D.1"}}

_GETATTRLIST = r"(?<![\w.])f?getattrlist(?:bulk|at)?\s*\("

# Source patterns, matched against code with comments and string literals removed.
SOURCE_PATTERNS: dict[str, list[tuple[str, str]]] = {
    "FileTimestamp": [
        ("attributesOfItem(atPath:)", r"\battributesOfItem\s*\(\s*atPath"),
        ("creationDate", r"\bcreationDate\b"),
        ("modificationDate", r"\bmodificationDate\b"),
        ("fileModificationDate", r"\bfileModificationDate\b"),
        ("contentModificationDateKey", r"\bcontentModificationDate(?:Key)?\b"),
        ("creationDateKey", r"\bcreationDateKey\b"),
        ("getattrlist", _GETATTRLIST),
        ("stat", r"(?<![\w.])stat\s*\([^()\n]*&"),
        ("fstat", r"(?<![\w.])fstat\s*\("),
        ("lstat", r"(?<![\w.])lstat\s*\("),
        ("fstatat", r"(?<![\w.])fstatat\s*\("),
    ],
    "SystemBootTime": [
        ("systemUptime", r"\bsystemUptime\b"),
        ("mach_absolute_time", r"\bmach_absolute_time\b"),
    ],
    "DiskSpace": [
        ("volume capacity keys", r"\bvolume(?:Available|Total)Capacity\w*"),
        ("systemFreeSize", r"\bsystemFreeSize\b"),
        ("systemSize", r"\bsystemSize\b"),
        ("statfs/statvfs", r"(?<![\w.])f?statv?fs\s*\("),
        ("getattrlist", _GETATTRLIST),
    ],
    "ActiveKeyboards": [
        ("activeInputModes", r"\bactiveInputModes\b"),
    ],
    "UserDefaults": [
        ("UserDefaults", r"\b(?:NS)?UserDefaults\b"),
        ("@AppStorage", r"@AppStorage\b"),
    ],
}
_COMPILED = {category: [(api, re.compile(rx)) for api, rx in pairs] for category, pairs in SOURCE_PATTERNS.items()}

# Binary evidence: undefined symbols (leading underscore and `$` variants removed) and selector names.
SYMBOLS = {
    "FileTimestamp": {"stat", "fstat", "lstat", "fstatat", "getattrlist", "getattrlistbulk", "fgetattrlist",
                      "getattrlistat", "NSFileCreationDate", "NSFileModificationDate",
                      "NSURLContentModificationDateKey", "NSURLCreationDateKey"},
    "SystemBootTime": {"mach_absolute_time"},
    "DiskSpace": {"statfs", "statvfs", "fstatfs", "fstatvfs", "getattrlist", "fgetattrlist", "getattrlistat",
                  "NSURLVolumeAvailableCapacityKey", "NSURLVolumeAvailableCapacityForImportantUsageKey",
                  "NSURLVolumeAvailableCapacityForOpportunisticUsageKey", "NSURLVolumeTotalCapacityKey",
                  "NSFileSystemFreeSize", "NSFileSystemSize"},
    "ActiveKeyboards": set(),
    "UserDefaults": {"OBJC_CLASS_$_NSUserDefaults"},
}
SELECTORS = {
    "FileTimestamp": {"attributesOfItemAtPath:error:", "fileModificationDate", "fileCreationDate"},
    "SystemBootTime": {"systemUptime"},
    "DiskSpace": set(),
    "ActiveKeyboards": {"activeInputModes"},
    "UserDefaults": {"standardUserDefaults", "initWithSuiteName:"},
}

# `xcodebuild test` embeds the hosted test bundle and these Xcode testing frameworks in the app it builds. An
# archive (what ships) never contains them, so they are reported as skipped rather than checked.
TEST_FRAMEWORKS = {"XCTest.framework", "XCTestCore.framework", "XCTestSupport.framework",
                   "XCTAutomationSupport.framework", "XCUIAutomation.framework", "XCUnit.framework",
                   "Testing.framework",
                   "libXCTestBundleInject.dylib", "libXCTestSwiftSupport.dylib", "lib_TestingInterop.dylib"}

# A test build also turns each local package that both the app and its tests link into a dynamic
# `<Package>_<hash>_PackageProduct.framework` inside the app; an archive links the same package statically into
# the app executable. Only in a test build (a `PlugIns/*.xctest` is present) is such a framework counted as the
# app's own code; anywhere else it is an embedded framework and needs its own manifest.
PACKAGE_PRODUCT = "_PackageProduct.framework"

SOURCE_SUFFIXES = {".swift", ".m", ".mm", ".c", ".h"}
BUNDLE_SUFFIXES = (".app", ".framework", ".appex", ".xpc")

SourceHits = dict[str, list[str]]  # category -> ["path:line (api)"]
BinaryReader = Callable[[pathlib.Path], tuple[set[str], bytes]]


# Manifest ----------------------------------------------------------------------------------------------------

def validate_manifest(document: object, owner: str) -> list[str]:
    """Structural and reason-code findings for one manifest."""
    if not isinstance(document, dict):
        return [f"{owner}: {MANIFEST} is not a dictionary"]
    findings = []
    if document.get("NSPrivacyTracking") is not False:
        findings.append(f"{owner}: NSPrivacyTracking must be present and false (ADR-0013: no tracking)")
    if document.get("NSPrivacyTrackingDomains", []) != []:
        findings.append(f"{owner}: NSPrivacyTrackingDomains must be empty")
    if not isinstance(document.get("NSPrivacyCollectedDataTypes", []), list):
        findings.append(f"{owner}: NSPrivacyCollectedDataTypes must be an array")
    entries = document.get("NSPrivacyAccessedAPITypes", [])
    if not isinstance(entries, list):
        return findings + [f"{owner}: NSPrivacyAccessedAPITypes must be an array"]
    seen = set()
    for entry in entries:
        kind = entry.get("NSPrivacyAccessedAPIType") if isinstance(entry, dict) else None
        category = kind[len(PREFIX):] if isinstance(kind, str) and kind.startswith(PREFIX) else None
        if category not in REASONS:
            findings.append(f"{owner}: unknown NSPrivacyAccessedAPIType {kind!r}")
            continue
        if category in seen:
            findings.append(f"{owner}: {kind} is declared more than once")
        seen.add(category)
        reasons = entry.get("NSPrivacyAccessedAPITypeReasons")
        if not isinstance(reasons, list) or not reasons:
            findings.append(f"{owner}: {kind} needs at least one reason")
            continue
        for reason in reasons:
            if reason in SDK_ONLY_REASONS.get(category, set()):
                findings.append(f"{owner}: {reason} under {kind} may only be declared by a third-party SDK")
            elif reason not in REASONS[category]:
                findings.append(f"{owner}: {reason!r} is not an approved reason for {kind}")
    return findings


def declared_categories(document: object) -> set[str]:
    if not isinstance(document, dict) or not isinstance(document.get("NSPrivacyAccessedAPITypes"), list):
        return set()
    kinds = (e.get("NSPrivacyAccessedAPIType") for e in document["NSPrivacyAccessedAPITypes"] if isinstance(e, dict))
    return {k[len(PREFIX):] for k in kinds if isinstance(k, str) and k.startswith(PREFIX)}


def load_manifest(bundle: pathlib.Path, owner: str) -> tuple[object | None, list[str]]:
    path = bundle / MANIFEST
    if not path.is_file():
        return None, [f"{owner}: {MANIFEST} is missing from {bundle.name}"]
    try:
        return plistlib.loads(path.read_bytes()), []
    except Exception as error:  # plistlib raises several unrelated types for malformed input
        return None, [f"{owner}: {MANIFEST} is not a readable property list ({error.__class__.__name__})"]


def coverage_findings(document: object, hits: SourceHits, binary: dict[str, set[str]]) -> list[str]:
    """Undeclared categories with evidence, and declared categories without any."""
    declared = declared_categories(document)
    findings = []
    for category in sorted(set(hits) | set(binary)):
        if category in declared:
            continue
        evidence = hits.get(category, [])[:5] + sorted(binary.get(category, set()))[:5]
        findings.append(f"app: uses {PREFIX}{category} but does not declare it: " + "; ".join(evidence))
    for category in sorted(declared - set(hits) - set(binary)):
        findings.append(f"app: declares {PREFIX}{category} but neither the linked sources nor the binary use it")
    return findings


# Sources -----------------------------------------------------------------------------------------------------

def strip_code(text: str) -> str:
    """Blank out comments and string literals, keeping newlines so line numbers survive."""
    out, i, n, depth = [], 0, len(text), 0
    while i < n:
        if depth:
            if text.startswith("/*", i):
                depth, i = depth + 1, i + 2
            elif text.startswith("*/", i):
                depth, i = depth - 1, i + 2
            else:
                out.append("\n" if text[i] == "\n" else " ")
                i += 1
        elif text.startswith("//", i):
            end = text.find("\n", i)
            i = n if end < 0 else end
        elif text.startswith("/*", i):
            depth, i = 1, i + 2
        elif text.startswith('"""', i):
            end = text.find('"""', i + 3)
            end = n if end < 0 else end + 3
            out.append('""' + "\n" * text.count("\n", i, end))
            i = end
        elif text[i] == '"':
            j = i + 1
            while j < n and text[j] not in '"\n':
                j += 2 if text[j] == "\\" else 1
            out.append('""')
            i = j + 1 if j < n and text[j] == '"' else j
        else:
            out.append(text[i])
            i += 1
    return "".join(out)


def scan_sources(roots: Iterable[pathlib.Path], relative_to: pathlib.Path | None = None) -> SourceHits:
    hits: SourceHits = {}
    for root in roots:
        files = [root] if root.is_file() else sorted(p for p in root.rglob("*") if p.suffix in SOURCE_SUFFIXES)
        for path in files:
            shown = path.relative_to(relative_to) if relative_to and path.is_relative_to(relative_to) else path
            code = strip_code(path.read_text(encoding="utf-8", errors="replace"))
            for number, line in enumerate(code.splitlines(), start=1):
                for category, patterns in _COMPILED.items():
                    for api, pattern in patterns:
                        if pattern.search(line):
                            hits.setdefault(category, []).append(f"{shown}:{number} ({api})")
    return hits


def _yaml_block(lines: list[str], start: int) -> list[str]:
    indent = len(lines[start]) - len(lines[start].lstrip())
    block = []
    for line in lines[start + 1:]:
        if line.strip() and not line.lstrip().startswith("#") and len(line) - len(line.lstrip()) <= indent:
            break
        block.append(line)
    return block


def app_package_names(project_yml: pathlib.Path, target: str = "Jovra") -> tuple[list[str], dict[str, str]]:
    """The packages the app target depends on, and every package's path, from the XcodeGen spec."""
    lines = project_yml.read_text().splitlines()
    paths, packages = {}, []
    for index, line in enumerate(lines):
        if line.rstrip() == "packages:":
            name = None
            for entry in _yaml_block(lines, index):
                if m := re.match(r"^  (\w[\w-]*):\s*$", entry):
                    name = m.group(1)
                elif (m := re.match(r"^\s+path:\s*(\S+)", entry)) and name:
                    paths[name] = m.group(1).strip("'\"")
        if line.rstrip() == "targets:":
            for offset, entry in enumerate(_yaml_block(lines, index), start=index + 1):
                if entry.rstrip() == f"  {target}:":
                    packages += re.findall(r"-\s*package:\s*(\w[\w-]*)", "\n".join(_yaml_block(lines, offset)))
    return packages, paths


def _package_targets(manifest: str) -> dict[str, list[str]]:
    targets = {}
    for m in re.finditer(r"\.(?:target|executableTarget)\(\s*name:\s*\"([^\"]+)\"", manifest):
        depth, j = 1, manifest.index("(", m.start()) + 1
        while depth and j < len(manifest):
            depth += {"(": 1, ")": -1}.get(manifest[j], 0)
            j += 1
        body = manifest[m.end():j]
        deps = re.search(r"dependencies:\s*\[(.*)\]", body, re.S)
        targets[m.group(1)] = re.findall(r"\"([^\"]+)\"", deps.group(1)) if deps else []
    return targets


def linked_source_roots(repo: pathlib.Path) -> list[pathlib.Path]:
    """ios/Jovra plus the source folder of every package target compiled into the app."""
    ios = repo / "ios"
    names, paths = app_package_names(ios / "project.yml")
    roots, visited = [ios / "Jovra"], set()
    queue = [(pathlib.Path(os.path.normpath(ios / paths.get(name, f"Packages/{name}"))), name) for name in names]
    while queue:
        package, target = queue.pop()
        key = (package.resolve(), target)
        if key in visited:
            continue
        visited.add(key)
        manifest = (package / "Package.swift").read_text()
        targets = _package_targets(manifest)
        source = package / "Sources" / target
        if target in targets and source.is_dir():
            roots.append(source)
        dependencies = {m.group(1).rstrip("/").split("/")[-1]: pathlib.Path(os.path.normpath(package / m.group(1)))
                        for m in re.finditer(r"\.package\(\s*path:\s*\"([^\"]+)\"", manifest)}
        # Dependency strings are local target names, or `.product(name:package:)` pairs whose product shares
        # its package's name (every local package here names its one library product after itself).
        for dependency in targets.get(target, []):
            if dependency in targets:
                queue.append((package, dependency))
            elif dependency in dependencies:
                queue.append((dependencies[dependency], dependency))
    return sorted(set(roots))


# Binary ------------------------------------------------------------------------------------------------------

def is_macho(path: pathlib.Path) -> bool:
    try:
        with path.open("rb") as handle:
            magic = handle.read(4)
    except OSError:
        return False
    return magic in {b"\xcf\xfa\xed\xfe", b"\xce\xfa\xed\xfe", b"\xca\xfe\xba\xbe", b"\xbe\xba\xfe\xca"}


def read_binary(path: pathlib.Path) -> tuple[set[str], bytes]:
    """Undefined symbol names (via `nm`) and the raw bytes (for selector names)."""
    result = subprocess.run(["xcrun", "nm", "-u", "-j", str(path)], capture_output=True, text=True)
    if result.returncode != 0:
        raise RuntimeError(f"nm failed on {path}: {result.stderr.strip()}")
    return set(result.stdout.split()), path.read_bytes()


def binary_categories(symbols: set[str], data: bytes) -> dict[str, set[str]]:
    names = {s[1:] if s.startswith("_") else s for s in symbols}
    names |= {n.split("$")[0] for n in names if not n.startswith("OBJC_")}
    found: dict[str, set[str]] = {}
    for category in REASONS:
        for name in SYMBOLS[category] & names:
            found.setdefault(category, set()).add(f"symbol {name}")
        for selector in SELECTORS[category]:
            if b"\x00" + selector.encode() + b"\x00" in data:
                found.setdefault(category, set()).add(f"selector {selector}")
    return found


def is_test_build(app: pathlib.Path) -> bool:
    return any((app / "PlugIns").glob("*.xctest"))


def test_build_package_frameworks(app: pathlib.Path) -> list[str]:
    """In a test build, the local packages shared by the app and its tests that Xcode made dynamic."""
    if not is_test_build(app):
        return []
    return sorted(f"Frameworks/{p.name}" for p in (app / "Frameworks").glob(f"*{PACKAGE_PRODUCT}"))


def owning_bundle(app: pathlib.Path, path: pathlib.Path, test_build: bool = False) -> pathlib.Path:
    for parent in path.parents:
        if parent == app or (test_build and parent.parent == app / "Frameworks"
                             and parent.name.endswith(PACKAGE_PRODUCT)):
            return app
        if parent.is_relative_to(app) and parent.name.endswith(BUNDLE_SUFFIXES):
            return parent
    return app


def _test_only(app: pathlib.Path, path: pathlib.Path, test_build: bool) -> pathlib.Path | None:
    """The test bundle, dSYM or (in a test build only) Xcode testing framework that contains `path`."""
    parts = path.relative_to(app).parts
    for index, part in enumerate(parts):
        injected = test_build and index == 1 and parts[0] == "Frameworks" and part in TEST_FRAMEWORKS
        if part.endswith((".xctest", ".dSYM")) or injected:
            return app.joinpath(*parts[:index + 1])
    return None


def test_only_paths(app: pathlib.Path) -> list[str]:
    """Test bundles, Xcode testing frameworks and debug symbols a test build put in the app (sorted)."""
    test_build = is_test_build(app)
    found = {_test_only(app, p, test_build) for p in app.rglob("*")} - {None}
    return sorted(str(p.relative_to(app)) for p in found if not any(p.is_relative_to(q) and p != q for q in found))


def scan_app_binaries(app: pathlib.Path, reader: BinaryReader) -> dict[pathlib.Path, dict[str, set[str]]]:
    owners: dict[pathlib.Path, dict[str, set[str]]] = {}
    test_build = is_test_build(app)
    for path in sorted(p for p in app.rglob("*") if p.is_file() and not p.is_symlink() and is_macho(p)):
        if _test_only(app, path, test_build):
            continue
        found = binary_categories(*reader(path))
        bucket = owners.setdefault(owning_bundle(app, path, test_build), {})
        for category, evidence in found.items():
            bucket.setdefault(category, set()).update(f"{path.relative_to(app)}: {e}" for e in evidence)
    return owners


# Check -------------------------------------------------------------------------------------------------------

def check(app: pathlib.Path, repo: pathlib.Path, read_binary: BinaryReader = read_binary) -> list[str]:
    app, repo = app.resolve(), repo.resolve()
    if not app.is_dir():
        return [f"{app} is not a built .app"]
    document, findings = load_manifest(app, "app")
    owners = scan_app_binaries(app, read_binary)
    for bundle, used in sorted(owners.items()):
        if bundle == app or not used:
            continue
        owner = str(bundle.relative_to(app))
        nested, problems = load_manifest(bundle, owner)
        findings += problems
        if nested is not None:
            findings += validate_manifest(nested, owner)
            for category in sorted(set(used) - declared_categories(nested)):
                findings.append(f"{owner}: uses {PREFIX}{category} but its own manifest does not declare it")
    if document is None:
        return findings
    findings += validate_manifest(document, "app")
    hits = scan_sources(linked_source_roots(repo), relative_to=repo)
    findings += coverage_findings(document, hits, owners.get(app, {}))
    return findings


def main(argv: list[str] | None = None) -> int:
    parser = argparse.ArgumentParser(description=__doc__.splitlines()[0])
    parser.add_argument("--app", required=True, type=pathlib.Path, help="the built Jovra.app")
    parser.add_argument("--repo", type=pathlib.Path, default=pathlib.Path(__file__).resolve().parents[2])
    args = parser.parse_args(argv)
    findings = check(args.app, args.repo)
    for finding in findings:
        print(f"FAIL {finding}")
    if findings:
        print(f"privacy manifest check: {len(findings)} finding(s) for {args.app.name}")
        return 1
    for skipped in test_only_paths(args.app.resolve()):
        print(f"skipped (test build only or debug symbols, never shipped code): {skipped}")
    for shared in test_build_package_frameworks(args.app.resolve()):
        print(f"counted as app code (dynamic only in a test build; archives link it statically): {shared}")
    document = plistlib.loads((args.app / MANIFEST).read_bytes())
    for entry in document.get("NSPrivacyAccessedAPITypes", []):
        print(f"declared {entry['NSPrivacyAccessedAPIType']}: {', '.join(entry['NSPrivacyAccessedAPITypeReasons'])}")
    print(f"privacy manifest check: PASS for {args.app.name}")
    return 0


if __name__ == "__main__":
    sys.exit(main())
