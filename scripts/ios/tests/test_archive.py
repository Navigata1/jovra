"""scripts/ios/archive.sh (T63, W1-04): the archive, export and validate pipeline's decisions.

The script runs against a fake repository root (JOVRA_ROOT) whose generate.sh and render.py only log, and fake
xcodebuild and xcrun executables on PATH that log every call and write the archive layout xcodebuild would. So the
tests run on Linux (CI job l10n) and check what the script asks the tools to do, in what order, and that it
checks the archive it gets back. The real unsigned archive is proven on the build Mac (evidence/ios/t63-archive-pipeline).
"""
import json
import os
import pathlib
import plistlib
import re
import shutil
import subprocess
import tempfile
import time
import unittest

REPO = pathlib.Path(__file__).resolve().parents[3]
SCRIPT = REPO / "scripts" / "ios" / "archive.sh"
EXPORT_OPTIONS = REPO / "scripts" / "ios" / "ExportOptions-AppStore.plist"
SIGNING_EXAMPLE = REPO / "ios" / "Config" / "Signing.example.xcconfig"
TEAM = "AB12CD34EF"

FAKE_XCODEBUILD = r'''#!/usr/bin/env python3
import json, os, pathlib, plistlib, sys
args = sys.argv[1:]
with open(os.environ["FAKE_LOG"], "a") as log:
    log.write(json.dumps(["xcodebuild"] + args) + "\n")
if args == ["-version"]:
    print("Xcode 99.0\nBuild version 99A1")
    sys.exit(0)
overrides = dict(a.split("=", 1) for a in args if "=" in a and not a.startswith("-"))
if "archive" in args:
    code = int(os.environ.get("FAKE_ARCHIVE_EXIT", "0"))
    if code:
        print("** ARCHIVE FAILED **")
        sys.exit(code)
    archive = pathlib.Path(args[args.index("-archivePath") + 1])
    app = archive / "Products" / "Applications" / "Jovra.app"
    (app / "SampleMedia").mkdir(parents=True)
    build = os.environ.get("FAKE_APP_BUILD", overrides.get("CURRENT_PROJECT_VERSION", "1"))
    marketing = os.environ.get("FAKE_APP_MARKETING", "0.1.0")
    (app / "Info.plist").write_bytes(plistlib.dumps({
        "CFBundleIdentifier": "com.islanddevcrew.jovra", "CFBundleShortVersionString": marketing,
        "CFBundleVersion": build, "DTPlatformName": os.environ.get("FAKE_PLATFORM", "iphoneos"),
        "MinimumOSVersion": "18.0", **json.loads(os.environ.get("FAKE_EXTRA_INFO", "{}"))}))
    for extra in json.loads(os.environ.get("FAKE_EXTRA_FILES", "[]")):
        (app / extra).parent.mkdir(parents=True, exist_ok=True)
        (app / extra).write_bytes(b"fake")
    (app / "SampleMedia" / "bundle-status.json").write_text(
        json.dumps({"status": os.environ.get("FAKE_SAMPLE_STATUS", "bundled"), "files": 11}))
    if overrides.get("CODE_SIGNING_ALLOWED") != "NO":
        (app / "embedded.mobileprovision").write_bytes(b"fake")
    (archive / "Info.plist").write_bytes(plistlib.dumps({"ApplicationProperties": {
        "ApplicationPath": "Applications/Jovra.app", "CFBundleIdentifier": "com.islanddevcrew.jovra",
        "CFBundleShortVersionString": marketing, "CFBundleVersion": build}}))
    print("** ARCHIVE SUCCEEDED **")
elif "-exportArchive" in args:
    export = pathlib.Path(args[args.index("-exportPath") + 1])
    export.mkdir(parents=True, exist_ok=True)
    (export / "Jovra.ipa").write_bytes(b"fake ipa")
    print("** EXPORT SUCCEEDED **")
'''

FAKE_XCRUN = r'''#!/usr/bin/env python3
import json, os, sys
with open(os.environ["FAKE_LOG"], "a") as log:
    log.write(json.dumps(["xcrun"] + sys.argv[1:]) + "\n")
if sys.argv[1:2] == ["altool"]:
    print("No errors validating archive")
    sys.exit(int(os.environ.get("FAKE_ALTOOL_EXIT", "0")))
sys.exit(3)
'''

FAKE_RENDER = r'''import json, os, sys
with open(os.environ["FAKE_LOG"], "a") as log:
    log.write(json.dumps(["render.py"] + sys.argv[1:]) + "\n")
sys.exit(int(os.environ.get("FAKE_RENDER_EXIT", "0")))
'''

FAKE_GENERATE = '''#!/usr/bin/env bash
python3 -c 'import json, os, sys; open(os.environ["FAKE_LOG"], "a").write(json.dumps(["generate.sh"]) + "\\n")'
'''


class ArchiveScriptTests(unittest.TestCase):
    def setUp(self):
        self.temp = tempfile.TemporaryDirectory()
        base = pathlib.Path(self.temp.name)
        self.root = base / "repo"
        self.out = base / "out"
        self.bin = base / "bin"
        self.log = base / "calls.jsonl"
        for folder in ("ios/Config", "scripts/ios", "scripts/media"):
            (self.root / folder).mkdir(parents=True)
        self.bin.mkdir()
        (self.root / "ios" / "project.yml").write_text(
            'settings:\n  base:\n    SWIFT_VERSION: "6.0"\n    MARKETING_VERSION: "0.1.0"\n    CURRENT_PROJECT_VERSION: "1"\n')
        shutil.copy(EXPORT_OPTIONS, self.root / "scripts" / "ios" / EXPORT_OPTIONS.name)
        (self.root / "scripts" / "media" / "render.py").write_text(FAKE_RENDER)
        for path, text in ((self.root / "scripts" / "ios" / "generate.sh", FAKE_GENERATE),
                           (self.bin / "xcodebuild", FAKE_XCODEBUILD), (self.bin / "xcrun", FAKE_XCRUN)):
            path.write_text(text)
            path.chmod(0o755)
        self.env = {k: v for k, v in os.environ.items()
                    if not k.startswith(("APP_STORE_CONNECT_", "IDC_BUILD_ROOT", "JOVRA_", "DERIVED_DATA"))}
        self.env.update(PATH=f"{self.bin}{os.pathsep}{os.environ['PATH']}", JOVRA_ROOT=str(self.root),
                        FAKE_LOG=str(self.log), JOVRA_ARCHIVE_MIN_FREE_GB="0")

    def tearDown(self):
        self.temp.cleanup()

    # Helpers

    def sign_with(self, text):
        (self.root / "ios" / "Config" / "Signing.xcconfig").write_text(text)

    def credentials(self):
        self.env.update(APP_STORE_CONNECT_API_KEY_ID="KEYID12345", APP_STORE_CONNECT_API_ISSUER_ID="issuer-uuid")

    def run_script(self, *args, **env):
        merged = dict(self.env, **env)
        return subprocess.run(["bash", str(SCRIPT), *args], env=merged, capture_output=True, text=True, timeout=60)

    def calls(self):
        if not self.log.exists():
            return []
        return [json.loads(line) for line in self.log.read_text().splitlines()]

    def tool_calls(self, name, marker=None):
        return [c for c in self.calls() if c[0] == name and (marker is None or marker in c)]

    def archive_call(self):
        archives = self.tool_calls("xcodebuild", "archive")
        self.assertEqual(len(archives), 1, self.calls())
        return archives[0]

    def assert_ok(self, result):
        self.assertEqual(result.returncode, 0, result.stdout + result.stderr)

    # Where output goes

    def test_refuses_without_output_or_build_root_and_creates_nothing(self):
        result = self.run_script()
        self.assertNotEqual(result.returncode, 0)
        self.assertIn("--output", result.stderr)
        self.assertIn("IDC_BUILD_ROOT", result.stderr)
        self.assertEqual(self.tool_calls("xcodebuild", "archive"), [])
        self.assertFalse(self.out.exists())

    def test_writes_under_idc_build_root_when_set(self):
        result = self.run_script("--build-number", "42", IDC_BUILD_ROOT=str(self.out))
        self.assert_ok(result)
        call = self.archive_call()
        archive = pathlib.Path(call[call.index("-archivePath") + 1])
        self.assertTrue(str(archive).startswith(str(self.out / "jovra-archive")), archive)
        self.assertTrue((archive / "Info.plist").is_file())
        derived = pathlib.Path(call[call.index("-derivedDataPath") + 1])
        self.assertTrue(str(derived).startswith(str(self.out)), derived)

    def test_output_argument_is_used_when_given(self):
        target = self.out / "explicit"
        result = self.run_script("--output", str(target), "--build-number", "42", IDC_BUILD_ROOT=str(self.out / "root"))
        self.assert_ok(result)
        call = self.archive_call()
        self.assertTrue(call[call.index("-archivePath") + 1].startswith(str(target)))
        self.assertFalse((self.out / "root").exists())

    def test_a_relative_output_is_made_absolute(self):
        result = subprocess.run(["bash", str(SCRIPT), "--output", "rel", "--build-number", "42"], env=self.env,
                                cwd=self.out.parent, capture_output=True, text=True, timeout=60)
        self.assert_ok(result)
        call = self.archive_call()
        for flag in ("-archivePath", "-derivedDataPath"):
            self.assertEqual(call[call.index(flag) + 1], str(self.out.parent / "rel" / "jovra-archive" /
                                                              ("0.1.0-42/Jovra.xcarchive" if flag == "-archivePath" else "DerivedData")))

    def test_refuses_to_overwrite_an_existing_archive(self):
        self.assert_ok(self.run_script("--output", str(self.out), "--build-number", "42"))
        second = self.run_script("--output", str(self.out), "--build-number", "42")
        self.assertNotEqual(second.returncode, 0)
        self.assertIn("already exists", second.stderr)
        self.assertEqual(len(self.tool_calls("xcodebuild", "archive")), 1)

    def test_prints_output_paths_and_free_space_before_and_after(self):
        result = self.run_script("--output", str(self.out), "--build-number", "42")
        self.assert_ok(result)
        self.assertRegex(result.stdout, r"free space before: .*" + re.escape(str(self.out)))
        self.assertRegex(result.stdout, r"free space after: .*" + re.escape(str(self.out)))
        self.assertIn(str(self.out / "jovra-archive" / "0.1.0-42" / "Jovra.xcarchive"), result.stdout)

    def test_refuses_when_output_volume_is_below_the_free_space_floor(self):
        result = self.run_script("--output", str(self.out), "--build-number", "42", JOVRA_ARCHIVE_MIN_FREE_GB="999999999")
        self.assertNotEqual(result.returncode, 0)
        self.assertIn("free", result.stderr)
        self.assertEqual(self.tool_calls("xcodebuild", "archive"), [])

    def test_refuses_a_free_space_floor_that_is_not_a_whole_number_of_gb(self):
        # A non-integer floor once broke the shell arithmetic inside the `if`, so the check was skipped
        # and the archive ran anyway. Each of these must stop the run before anything is built.
        for bad in ("0.5", "7.5", "1e3", "abc", "-1", " 8", "8 ", "0x10", "1234567890"):
            result = self.run_script("--output", str(self.out), "--build-number", "42", JOVRA_ARCHIVE_MIN_FREE_GB=bad)
            self.assertEqual(result.returncode, 1, f"{bad!r}: {result.stdout}{result.stderr}")
            self.assertIn("JOVRA_ARCHIVE_MIN_FREE_GB", result.stderr, bad)
            self.assertNotIn("syntax error", result.stderr, bad)
        self.assertEqual(self.calls(), [])
        self.assertFalse(self.out.exists())

    def test_a_free_space_floor_with_a_leading_zero_is_read_as_decimal(self):
        # Shell arithmetic would read 08 as a broken octal number; the floor is decimal GB.
        self.assert_ok(self.run_script("--output", str(self.out), "--build-number", "42", JOVRA_ARCHIVE_MIN_FREE_GB="00"))
        result = self.run_script("--output", str(self.out), "--build-number", "43", JOVRA_ARCHIVE_MIN_FREE_GB="099999999")
        self.assertEqual(result.returncode, 1, result.stdout + result.stderr)
        self.assertIn("not enough free space", result.stderr)
        self.assertEqual(len(self.tool_calls("xcodebuild", "archive")), 1)

    # Sample media and versions

    def test_renders_sample_media_and_generates_the_project_before_archiving(self):
        self.assert_ok(self.run_script("--output", str(self.out), "--build-number", "42"))
        names = [c[0] if c[0] != "xcodebuild" else ("archive" if "archive" in c else c[1]) for c in self.calls()]
        self.assertIn("render.py", names)
        self.assertLess(names.index("render.py"), names.index("archive"))
        self.assertLess(names.index("generate.sh"), names.index("archive"))
        render = self.tool_calls("render.py")[0]
        self.assertIn("--check", render)  # never rewrites committed ground truth
        self.assertEqual(render[render.index("--set") + 1], "sample")

    def test_stops_before_archiving_when_sample_media_cannot_be_rendered(self):
        result = self.run_script("--output", str(self.out), "--build-number", "42", FAKE_RENDER_EXIT="1")
        self.assertNotEqual(result.returncode, 0)
        self.assertIn("sample media", result.stderr.lower())
        self.assertEqual(self.tool_calls("xcodebuild", "archive"), [])

    def test_archives_release_for_generic_ios_with_the_build_number_override(self):
        self.assert_ok(self.run_script("--output", str(self.out), "--build-number", "42"))
        call = self.archive_call()
        self.assertEqual(call[call.index("-configuration") + 1], "Release")
        self.assertEqual(call[call.index("-scheme") + 1], "Jovra")
        self.assertEqual(call[call.index("-destination") + 1], "generic/platform=iOS")
        self.assertIn("CURRENT_PROJECT_VERSION=42", call)
        self.assertFalse(any(a.startswith("MARKETING_VERSION=") for a in call), "marketing version comes from the project")

    def test_default_build_number_is_a_monotonic_utc_timestamp(self):
        before = time.strftime("%Y%m%d%H%M%S", time.gmtime())
        self.assert_ok(self.run_script("--output", str(self.out)))
        time.sleep(1.1)
        self.assert_ok(self.run_script("--output", str(self.out)))
        numbers = [next(a.split("=", 1)[1] for a in c if a.startswith("CURRENT_PROJECT_VERSION="))
                   for c in self.tool_calls("xcodebuild", "archive")]
        self.assertEqual(len(numbers), 2)
        for number in numbers:
            self.assertRegex(number, r"^\d{14}$")
            self.assertGreaterEqual(int(number), int(before))
        self.assertGreater(int(numbers[1]), int(numbers[0]))

    def test_rejects_a_build_number_app_store_connect_would_refuse(self):
        for bad in ("1.2.3.4", "abc", "1..2", "", "0042x"):
            result = self.run_script("--output", str(self.out), "--build-number", bad)
            self.assertNotEqual(result.returncode, 0, bad)
            self.assertIn("build number", result.stderr.lower(), bad)
        self.assertEqual(self.tool_calls("xcodebuild", "archive"), [])

    def test_marketing_version_comes_from_the_project(self):
        (self.root / "ios" / "project.yml").write_text('settings:\n  base:\n    MARKETING_VERSION: "2.3.4"\n')
        result = self.run_script("--output", str(self.out), "--build-number", "7", FAKE_APP_MARKETING="2.3.4")
        self.assert_ok(result)
        self.assertIn("2.3.4 (7)", result.stdout)
        info = json.loads((self.out / "jovra-archive" / "2.3.4-7" / "build-info.json").read_text())
        self.assertEqual((info["marketingVersion"], info["buildNumber"], info["signed"]), ("2.3.4", "7", False))

    # Checking the archive it gets back

    def test_fails_when_the_archived_build_number_is_not_the_override(self):
        result = self.run_script("--output", str(self.out), "--build-number", "42", FAKE_APP_BUILD="1")
        self.assertNotEqual(result.returncode, 0)
        self.assertIn("CFBundleVersion", result.stderr)

    def test_fails_when_the_archived_marketing_version_differs_from_the_project(self):
        result = self.run_script("--output", str(self.out), "--build-number", "42", FAKE_APP_MARKETING="9.9.9")
        self.assertNotEqual(result.returncode, 0)
        self.assertIn("CFBundleShortVersionString", result.stderr)

    def test_fails_when_the_archive_does_not_carry_the_sample_media(self):
        result = self.run_script("--output", str(self.out), "--build-number", "42", FAKE_SAMPLE_STATUS="skipped")
        self.assertNotEqual(result.returncode, 0)
        self.assertIn("SampleMedia", result.stderr)

    def test_fails_when_the_archive_is_not_an_iphoneos_build(self):
        result = self.run_script("--output", str(self.out), "--build-number", "42", FAKE_PLATFORM="iphonesimulator")
        self.assertNotEqual(result.returncode, 0)
        self.assertIn("iphoneos", result.stderr)

    # W1-02: the shipped app declares and carries only what v1 ships.

    def test_a_clean_v1_archive_passes_the_hygiene_check(self):
        result = self.run_script("--output", str(self.out), "--build-number", "42")
        self.assertEqual(result.returncode, 0, result.stderr)

    def test_fails_when_the_archive_declares_a_key_v1_does_not_ship(self):
        for key, value in (("NSHealthUpdateUsageDescription", "workouts"), ("NSLocalNetworkUsageDescription", "Room"),
                           ("NSBonjourServices", ["_jovra-room._tcp"]), ("JovraStudioEnvironment", "demo")):
            with self.subTest(key=key):
                shutil.rmtree(self.out, ignore_errors=True)
                result = self.run_script("--output", str(self.out), "--build-number", "42",
                                         FAKE_EXTRA_INFO=json.dumps({key: value}))
                self.assertNotEqual(result.returncode, 0)
                self.assertIn(key, result.stderr)

    def test_fails_when_the_archive_permits_the_studio_render_task(self):
        tasks = ["com.islanddevcrew.jovra.processing.overnight", "com.islanddevcrew.jovra.continued.studio-render"]
        result = self.run_script("--output", str(self.out), "--build-number", "42",
                                 FAKE_EXTRA_INFO=json.dumps({"BGTaskSchedulerPermittedIdentifiers": tasks}))
        self.assertNotEqual(result.returncode, 0)
        self.assertIn("studio-render", result.stderr)

    def test_fails_when_the_archive_carries_test_fixtures_or_the_studio_sample(self):
        for extra in ("fixture-camera-720p30.mp4", "fixture-camera.truth.json", "StudioSample/sync-map.json"):
            with self.subTest(extra=extra):
                shutil.rmtree(self.out, ignore_errors=True)
                result = self.run_script("--output", str(self.out), "--build-number", "42",
                                         FAKE_EXTRA_FILES=json.dumps([extra]))
                self.assertNotEqual(result.returncode, 0)
                self.assertIn(pathlib.PurePosixPath(extra).parts[0], result.stderr)

    def test_archive_failure_stops_the_run_and_names_the_log(self):
        result = self.run_script("--output", str(self.out), "--build-number", "42", FAKE_ARCHIVE_EXIT="65")
        self.assertNotEqual(result.returncode, 0)
        self.assertIn("archive.log", result.stderr)
        self.assertEqual(self.tool_calls("xcodebuild", "-exportArchive"), [])

    # Unsigned path (no team)

    def test_without_a_team_it_is_an_unsigned_archive_build_check_only(self):
        self.credentials()  # credentials alone never lead to validation of an unsigned build
        result = self.run_script("--output", str(self.out), "--build-number", "42")
        self.assert_ok(result)
        call = self.archive_call()
        self.assertIn("CODE_SIGNING_ALLOWED=NO", call)
        self.assertFalse(any(a.startswith("DEVELOPMENT_TEAM=") and a != "DEVELOPMENT_TEAM=" for a in call))
        self.assertNotIn("-allowProvisioningUpdates", call)
        self.assertEqual(self.tool_calls("xcodebuild", "-exportArchive"), [])
        self.assertEqual(self.tool_calls("xcrun"), [])
        self.assertIn("unsigned archive build check only", result.stdout.lower())
        self.assertIn("not exported", result.stdout.lower())
        self.assertIn("not validated", result.stdout.lower())

    # Signed path (team from the untracked Signing.xcconfig)

    def test_reads_the_team_from_signing_xcconfig_and_exports_for_app_store_connect(self):
        self.sign_with(f"// local only\nDEVELOPMENT_TEAM = {TEAM}\n")
        result = self.run_script("--output", str(self.out), "--build-number", "42")
        self.assert_ok(result)
        call = self.archive_call()
        self.assertIn(f"DEVELOPMENT_TEAM={TEAM}", call)
        self.assertNotIn("CODE_SIGNING_ALLOWED=NO", call)
        self.assertIn("-allowProvisioningUpdates", call)
        exports = self.tool_calls("xcodebuild", "-exportArchive")
        self.assertEqual(len(exports), 1)
        export = exports[0]
        options = plistlib.loads(pathlib.Path(export[export.index("-exportOptionsPlist") + 1]).read_bytes())
        self.assertEqual(options["method"], "app-store-connect")
        self.assertEqual(options["destination"], "export")
        self.assertEqual(options["teamID"], TEAM)
        self.assertEqual(export[export.index("-archivePath") + 1], call[call.index("-archivePath") + 1])
        self.assertTrue((self.out / "jovra-archive" / "0.1.0-42" / "export" / "Jovra.ipa").is_file())
        self.assertEqual(self.tool_calls("xcrun"), [])
        self.assertIn("not validated", result.stdout.lower())
        self.assertNotIn(TEAM, result.stdout + result.stderr, "the team id stays out of logs that get pasted into PRs")

    def test_validates_with_altool_only_when_credentials_are_in_the_environment(self):
        self.sign_with(f"DEVELOPMENT_TEAM = {TEAM}\n")
        self.credentials()
        result = self.run_script("--output", str(self.out), "--build-number", "42")
        self.assert_ok(result)
        validations = self.tool_calls("xcrun", "--validate-app")
        self.assertEqual(len(validations), 1)
        call = validations[0]
        self.assertEqual(call[1], "altool")
        self.assertTrue(call[call.index("--validate-app") + 1].endswith("export/Jovra.ipa"))
        self.assertEqual(call[call.index("--api-key") + 1], "KEYID12345")
        self.assertEqual(call[call.index("--api-issuer") + 1], "issuer-uuid")
        self.assertNotIn("KEYID12345", result.stdout + result.stderr)
        self.assertIn("validated", result.stdout.lower())

    def test_validation_failure_fails_the_run(self):
        self.sign_with(f"DEVELOPMENT_TEAM = {TEAM}\n")
        self.credentials()
        result = self.run_script("--output", str(self.out), "--build-number", "42", FAKE_ALTOOL_EXIT="1")
        self.assertNotEqual(result.returncode, 0)

    def test_only_one_of_the_two_credentials_is_an_error(self):
        self.sign_with(f"DEVELOPMENT_TEAM = {TEAM}\n")
        result = self.run_script("--output", str(self.out), "--build-number", "42", APP_STORE_CONNECT_API_KEY_ID="KEYID12345")
        self.assertNotEqual(result.returncode, 0)
        self.assertIn("APP_STORE_CONNECT_API_ISSUER_ID", result.stderr)
        self.assertEqual(self.tool_calls("xcodebuild", "archive"), [])

    def test_never_uploads(self):
        self.sign_with(f"DEVELOPMENT_TEAM = {TEAM}\n")
        self.credentials()
        self.assert_ok(self.run_script("--output", str(self.out), "--build-number", "42"))
        flat = [a for c in self.calls() for a in c]
        self.assertFalse([a for a in flat if "upload" in a.lower() and a != "uploadSymbols"], self.calls())
        self.assertNotRegex(SCRIPT.read_text(), r"--upload-(app|package)")

    def test_a_placeholder_or_malformed_team_is_refused_not_silently_unsigned(self):
        for text in (SIGNING_EXAMPLE.read_text(), "DEVELOPMENT_TEAM = abc\n", "DEVELOPMENT_TEAM =\n", "// nothing\n"):
            self.sign_with(text)
            result = self.run_script("--output", str(self.out), "--build-number", "42")
            self.assertNotEqual(result.returncode, 0, text)
            self.assertIn("Signing.xcconfig", result.stderr)
        self.assertEqual(self.tool_calls("xcodebuild", "archive"), [])

    # Committed files

    def test_committed_export_options_export_for_app_store_connect_without_a_team(self):
        options = plistlib.loads(EXPORT_OPTIONS.read_bytes())
        self.assertEqual(options["method"], "app-store-connect")
        self.assertEqual(options["destination"], "export")  # "upload" would send the build to App Store Connect
        self.assertEqual(options["signingStyle"], "automatic")
        self.assertIs(options["manageAppVersionAndBuildNumber"], False)  # keep the build number the script set
        self.assertNotIn("teamID", options)

    def test_the_signing_config_is_ignored_and_the_example_is_only_a_placeholder(self):
        ignored = subprocess.run(["git", "-C", str(REPO), "check-ignore", "-q", "ios/Config/Signing.xcconfig"])
        self.assertEqual(ignored.returncode, 0, "ios/Config/Signing.xcconfig must be git-ignored")
        tracked = subprocess.run(["git", "-C", str(REPO), "ls-files", "--error-unmatch", "ios/Config/Signing.xcconfig"],
                                 capture_output=True)
        self.assertNotEqual(tracked.returncode, 0, "ios/Config/Signing.xcconfig must never be committed")
        values = re.findall(r"^\s*DEVELOPMENT_TEAM\s*=\s*(\S*)", SIGNING_EXAMPLE.read_text(), re.M)
        self.assertEqual(len(values), 1)
        self.assertNotRegex(values[0], r"^[A-Z0-9]{10}$")

    def test_the_script_hard_codes_no_machine_path(self):
        text = SCRIPT.read_text()
        # macOS's own /System/Volumes/Data (the system data volume it reports free space on) is not a machine path.
        for private in (r"/Users/", r"(?<!/System)/Volumes/", r"idc-ssd-build", r"/tmp/"):
            self.assertIsNone(re.search(private, text), private)


if __name__ == "__main__":
    unittest.main()
