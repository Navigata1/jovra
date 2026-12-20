"""check_privacy_manifest: the built app carries an honest privacy manifest that covers every required-reason API."""
import contextlib
import importlib.util
import io
import pathlib
import plistlib
import tempfile
import textwrap
import unittest

REPO = pathlib.Path(__file__).resolve().parents[3]
SCRIPT = REPO / "scripts" / "ci" / "check_privacy_manifest.py"
spec = importlib.util.spec_from_file_location("check_privacy_manifest", SCRIPT)
checker = importlib.util.module_from_spec(spec)
spec.loader.exec_module(checker)

MACHO = b"\xcf\xfa\xed\xfe" + b"\x00" * 60  # 64-bit little-endian Mach-O magic


def manifest(*accessed, tracking=False, domains=(), collected=()):
    return {
        "NSPrivacyTracking": tracking,
        "NSPrivacyTrackingDomains": list(domains),
        "NSPrivacyCollectedDataTypes": list(collected),
        "NSPrivacyAccessedAPITypes": [
            {"NSPrivacyAccessedAPIType": f"NSPrivacyAccessedAPICategory{category}",
             "NSPrivacyAccessedAPITypeReasons": list(reasons)}
            for category, reasons in accessed
        ],
    }


class Fixture:
    """A throwaway repository (project.yml, packages, app sources) and a built .app to check."""

    def __init__(self, root: pathlib.Path):
        self.root = root
        self.app = root / "Build" / "Jovra.app"
        self.app.mkdir(parents=True)
        (self.app / "Jovra").write_bytes(MACHO)
        self.write("ios/project.yml", """
            name: Jovra
            packages:
              Linked:
                path: Packages/Linked
              Unlinked:
                path: Packages/Unlinked
            targets:
              Jovra:
                type: application
                dependencies:
                  - package: Linked
              JovraTests:
                dependencies:
                  - target: Jovra
                  - package: Unlinked
            """)
        self.write("ios/Packages/Linked/Package.swift", """
            let package = Package(
                name: "Linked",
                products: [.library(name: "Linked", targets: ["Linked"])],
                dependencies: [.package(path: "../Shared")],
                targets: [
                    .target(name: "Linked", dependencies: [.product(name: "Shared", package: "Shared")]),
                    .target(name: "LinkedBench", dependencies: ["Linked"]),
                    .testTarget(name: "LinkedTests", dependencies: ["Linked"]),
                ]
            )
            """)
        self.write("ios/Packages/Shared/Package.swift", """
            let package = Package(
                name: "Shared",
                products: [.library(name: "Shared", targets: ["Shared"])],
                targets: [.target(name: "Shared")]
            )
            """)
        self.write("ios/Packages/Unlinked/Package.swift", """
            let package = Package(name: "Unlinked", targets: [.target(name: "Unlinked")])
            """)
        self.write("ios/Jovra/App/App.swift", "struct App {}\n")

    def write(self, relative, text):
        path = self.root / relative
        path.parent.mkdir(parents=True, exist_ok=True)
        path.write_text(textwrap.dedent(text).lstrip("\n"))
        return path

    def ship(self, document, bundle=None):
        bundle = bundle or self.app
        (bundle / "PrivacyInfo.xcprivacy").write_bytes(plistlib.dumps(document))

    def check(self, symbols=None):
        symbols = symbols or {}
        return checker.check(self.app, self.root, read_binary=lambda path: symbols.get(path.name, (set(), b"")))


class FixtureTestCase(unittest.TestCase):
    def setUp(self):
        directory = tempfile.TemporaryDirectory()
        self.addCleanup(directory.cleanup)
        self.repo = Fixture(pathlib.Path(directory.name))

    def assertFinding(self, findings, *fragments):
        matches = [f for f in findings if all(fragment in f for fragment in fragments)]
        self.assertTrue(matches, f"no finding contains {fragments!r} in {findings!r}")


class ManifestPresenceTests(FixtureTestCase):
    def test_an_app_without_a_manifest_fails(self):
        self.assertFinding(self.repo.check(), "PrivacyInfo.xcprivacy", "missing")

    def test_an_app_with_an_accurate_manifest_passes(self):
        self.repo.write("ios/Jovra/App/Settings.swift", "let defaults = UserDefaults.standard\n")
        self.repo.ship(manifest(("UserDefaults", ["CA92.1"])))
        self.assertEqual(self.repo.check(), [])

    def test_a_manifest_that_is_not_a_property_list_fails(self):
        (self.repo.app / "PrivacyInfo.xcprivacy").write_text("not a plist")
        self.assertFinding(self.repo.check(), "PrivacyInfo.xcprivacy", "property list")


class ManifestContentTests(FixtureTestCase):
    def setUp(self):
        super().setUp()
        self.repo.write("ios/Jovra/App/Settings.swift", "let defaults = UserDefaults.standard\n")

    def test_tracking_must_be_declared_false(self):
        self.repo.ship(manifest(("UserDefaults", ["CA92.1"]), tracking=True))
        self.assertFinding(self.repo.check(), "NSPrivacyTracking", "false")

    def test_tracking_domains_must_be_empty(self):
        self.repo.ship(manifest(("UserDefaults", ["CA92.1"]), domains=["metrics.example.com"]))
        self.assertFinding(self.repo.check(), "NSPrivacyTrackingDomains", "empty")

    def test_a_reason_from_another_category_is_refused(self):
        self.repo.ship(manifest(("UserDefaults", ["C617.1"])))
        self.assertFinding(self.repo.check(), "'C617.1'", "NSPrivacyAccessedAPICategoryUserDefaults")

    def test_a_reason_reserved_for_third_party_sdks_is_refused_for_the_app(self):
        self.repo.ship(manifest(("UserDefaults", ["C56D.1"])))
        self.assertFinding(self.repo.check(), "C56D.1", "third-party SDK")

    def test_an_unknown_category_is_refused(self):
        self.repo.ship(manifest(("UserDefaults", ["CA92.1"]), ("Location", ["CA92.1"])))
        self.assertFinding(self.repo.check(), "unknown", "NSPrivacyAccessedAPICategoryLocation")

    def test_a_category_declared_twice_is_refused(self):
        self.repo.ship(manifest(("UserDefaults", ["CA92.1"]), ("UserDefaults", ["1C8F.1"])))
        self.assertFinding(self.repo.check(), "more than once")

    def test_a_category_needs_at_least_one_reason(self):
        self.repo.ship(manifest(("UserDefaults", [])))
        self.assertFinding(self.repo.check(), "UserDefaults", "at least one reason")


class SourceCoverageTests(FixtureTestCase):
    def test_an_undeclared_api_in_a_linked_package_fails_with_its_file_and_line(self):
        self.repo.write("ios/Packages/Linked/Sources/Linked/Store.swift", """
            import Foundation
            func size(_ path: String) throws -> Any? {
                try FileManager.default.attributesOfItem(atPath: path)[.size]
            }
            """)
        self.repo.ship(manifest())
        self.assertFinding(self.repo.check(), "FileTimestamp", "ios/Packages/Linked/Sources/Linked/Store.swift:3")

    def test_packages_reached_through_a_linked_package_are_scanned(self):
        self.repo.write("ios/Packages/Shared/Sources/Shared/Clock.swift",
                        "let now = ProcessInfo.processInfo.systemUptime\n")
        self.repo.ship(manifest())
        self.assertFinding(self.repo.check(), "SystemBootTime", "Shared/Clock.swift:1")

    def test_targets_and_packages_the_app_does_not_link_are_not_scanned(self):
        self.repo.write("ios/Packages/Unlinked/Sources/Unlinked/Clock.swift", "let t = mach_absolute_time()\n")
        self.repo.write("ios/Packages/Linked/Sources/LinkedBench/Disk.swift", "var s = statfs(); statfs(p, &s)\n")
        self.repo.write("ios/Packages/Linked/Tests/LinkedTests/Keys.swift", "_ = UITextInputMode.activeInputModes\n")
        self.repo.ship(manifest())
        self.assertEqual(self.repo.check(), [])

    def test_comments_and_string_literals_are_not_api_use(self):
        self.repo.write("ios/Jovra/App/Notes.swift", '''
            // mach_absolute_time pauses in sleep; UserDefaults is not used here.
            /* volumeAvailableCapacityKey /* nested */ systemUptime */
            let help = "Uses UserDefaults and fstat(fd, &s)"
            let long = """
                activeInputModes
                """
            ''')
        self.repo.ship(manifest())
        self.assertEqual(self.repo.check(), [])

    def test_the_stat_function_counts_but_the_stat_struct_and_stat_methods_do_not(self):
        self.repo.write("ios/Jovra/App/Stats.swift", """
            var info = stat()
            let won = try StatsEngine.stat(.points, in: timeline)
            let value = stat("review.needsReview")
            """)
        self.repo.ship(manifest())
        self.assertEqual(self.repo.check(), [])
        self.repo.write("ios/Jovra/App/Disk.swift", "guard stat(path, &info) == 0 else { return }\n")
        self.assertFinding(self.repo.check(), "FileTimestamp", "ios/Jovra/App/Disk.swift:1 (stat)")

    def test_app_storage_counts_as_user_defaults(self):
        self.repo.write("ios/Jovra/App/Look.swift", '@AppStorage("appearance") private var appearance = 0\n')
        self.repo.ship(manifest())
        self.assertFinding(self.repo.check(), "UserDefaults", "Look.swift:1 (@AppStorage)")

    def test_a_declared_category_without_any_use_fails(self):
        self.repo.ship(manifest(("DiskSpace", ["E174.1"])))
        self.assertFinding(self.repo.check(), "declares NSPrivacyAccessedAPICategoryDiskSpace", "neither")


class BinaryCoverageTests(FixtureTestCase):
    def test_an_undeclared_symbol_in_the_app_executable_fails(self):
        self.repo.ship(manifest())
        findings = self.repo.check({"Jovra": ({"_statfs", "_objc_msgSend"}, MACHO)})
        self.assertFinding(findings, "DiskSpace", "Jovra: symbol statfs")

    def test_an_objective_c_selector_in_the_app_executable_counts(self):
        self.repo.ship(manifest())
        findings = self.repo.check({"Jovra": (set(), MACHO + b"\x00systemUptime\x00")})
        self.assertFinding(findings, "SystemBootTime", "selector systemUptime")

    def test_a_declared_category_backed_only_by_the_binary_passes(self):
        self.repo.ship(manifest(("UserDefaults", ["CA92.1"])))
        self.assertEqual(self.repo.check({"Jovra": ({"_OBJC_CLASS_$_NSUserDefaults"}, MACHO)}), [])

    def test_an_embedded_framework_that_uses_an_api_needs_its_own_manifest(self):
        framework = self.repo.app / "Frameworks" / "Kit.framework"
        framework.mkdir(parents=True)
        (framework / "Kit").write_bytes(MACHO)
        self.repo.ship(manifest())
        symbols = {"Kit": ({"_mach_absolute_time"}, MACHO)}
        self.assertFinding(self.repo.check(symbols), "Frameworks/Kit.framework", "PrivacyInfo.xcprivacy", "missing")
        self.repo.ship(manifest(("SystemBootTime", ["35F9.1"])), bundle=framework)
        self.assertEqual(self.repo.check(symbols), [])

    def test_test_bundles_and_xcode_testing_frameworks_in_a_test_build_are_not_shipped_code(self):
        # `xcodebuild test` embeds the hosted test bundle and Xcode's testing frameworks in the app; an archive
        # never contains them, so their symbols are not the app's API use.
        tests = self.repo.app / "PlugIns" / "JovraTests.xctest"
        (tests / "Frameworks").mkdir(parents=True)
        (tests / "JovraTests").write_bytes(MACHO)
        # XCTAutomationSupport is what the hosted CI runner's Xcode embedded (ios-app run 50623786641).
        for name in ("XCTest.framework", "Testing.framework", "XCUIAutomation.framework",
                     "XCTAutomationSupport.framework"):
            (self.repo.app / "Frameworks" / name).mkdir(parents=True)
            (self.repo.app / "Frameworks" / name / name.split(".")[0]).write_bytes(MACHO)
        (self.repo.app / "Frameworks" / "libXCTestSwiftSupport.dylib").write_bytes(MACHO)
        self.repo.ship(manifest())
        uses = ({"_mach_absolute_time", "_statfs"}, MACHO + b"\x00activeInputModes\x00")
        symbols = {name: uses for name in ("JovraTests", "XCTest", "Testing", "XCUIAutomation",
                                           "XCTAutomationSupport", "libXCTestSwiftSupport.dylib")}
        self.assertEqual(self.repo.check(symbols), [])
        self.assertEqual(checker.test_only_paths(self.repo.app), [
            "Frameworks/Testing.framework", "Frameworks/XCTAutomationSupport.framework", "Frameworks/XCTest.framework",
            "Frameworks/XCUIAutomation.framework", "Frameworks/libXCTestSwiftSupport.dylib",
            "PlugIns/JovraTests.xctest"])

    def test_testing_frameworks_outside_a_test_build_are_checked_like_any_framework(self):
        framework = self.repo.app / "Frameworks" / "XCTest.framework"
        framework.mkdir(parents=True)
        (framework / "XCTest").write_bytes(MACHO)
        self.repo.ship(manifest())
        findings = self.repo.check({"XCTest": ({"_mach_absolute_time"}, MACHO)})
        self.assertFinding(findings, "Frameworks/XCTest.framework", "missing")

    def test_debug_symbols_next_to_a_test_bundle_are_not_code(self):
        # A Release test build puts the test bundle's dSYM in PlugIns; its DWARF file is a Mach-O full of names.
        dwarf = self.repo.app / "PlugIns" / "JovraTests.xctest.dSYM" / "Contents" / "Resources" / "DWARF"
        dwarf.mkdir(parents=True)
        (dwarf / "JovraTests").write_bytes(MACHO)
        (self.repo.app / "PlugIns" / "JovraTests.xctest").mkdir()
        self.repo.ship(manifest())
        symbols = {"JovraTests": (set(), MACHO + b"\x00systemUptime\x00activeInputModes\x00")}
        self.assertEqual(self.repo.check(symbols), [])
        self.assertIn("PlugIns/JovraTests.xctest.dSYM", checker.test_only_paths(self.repo.app))

    def package_product(self, name="JovraCore_-53A7585A580D8F6C_PackageProduct.framework"):
        framework = self.repo.app / "Frameworks" / name
        framework.mkdir(parents=True)
        (framework / name.split(".")[0]).write_bytes(MACHO)
        return {name.split(".")[0]: ({"_fstat"}, MACHO)}

    def test_in_a_test_build_a_shared_package_framework_is_the_apps_own_code(self):
        # A test build turns a local package that both the app and its tests link into a dynamic
        # `<Package>_<hash>_PackageProduct.framework`; an archive links the same package statically.
        tests = self.repo.app / "PlugIns" / "JovraTests.xctest"
        tests.mkdir(parents=True)
        symbols = self.package_product()
        self.repo.ship(manifest())
        self.assertFinding(self.repo.check(symbols), "app: uses NSPrivacyAccessedAPICategoryFileTimestamp",
                           "JovraCore_-53A7585A580D8F6C_PackageProduct.framework/")
        self.repo.ship(manifest(("FileTimestamp", ["C617.1"])))
        self.assertEqual(self.repo.check(symbols), [])

    def test_outside_a_test_build_a_package_framework_needs_its_own_manifest(self):
        symbols = self.package_product()
        self.repo.ship(manifest(("FileTimestamp", ["C617.1"])))
        self.assertFinding(self.repo.check(symbols), "JovraCore_-53A7585A580D8F6C_PackageProduct.framework",
                           "missing")

    def test_a_framework_that_only_looks_like_a_testing_framework_is_still_checked(self):
        framework = self.repo.app / "Frameworks" / "XCTestimonials.framework"
        framework.mkdir(parents=True)
        (framework / "XCTestimonials").write_bytes(MACHO)
        self.repo.ship(manifest())
        findings = self.repo.check({"XCTestimonials": ({"_mach_absolute_time"}, MACHO)})
        self.assertFinding(findings, "Frameworks/XCTestimonials.framework", "missing")

    def test_non_mach_o_files_are_not_read(self):
        (self.repo.app / "notes.json").write_text("{}")
        self.repo.ship(manifest())
        self.assertEqual(self.repo.check({"notes.json": ({"_statfs"}, b"")}), [])


class CommittedManifestTests(unittest.TestCase):
    """The real manifest against the real sources: what CI enforces on the built app, minus the binary."""

    def test_the_committed_manifest_is_valid_and_covers_every_linked_source_hit(self):
        path = REPO / "ios" / "Jovra" / "Resources" / "PrivacyInfo.xcprivacy"
        self.assertTrue(path.is_file(), "ios/Jovra/Resources/PrivacyInfo.xcprivacy is missing")
        document = plistlib.loads(path.read_bytes())
        self.assertEqual(checker.validate_manifest(document, owner="app"), [])
        hits = checker.scan_sources(checker.linked_source_roots(REPO))
        self.assertEqual(checker.coverage_findings(document, hits, binary={}), [])


if __name__ == "__main__":
    unittest.main()
