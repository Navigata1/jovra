"""String Catalog ownership: a PR may edit only the tables of its ticket's owned areas."""
import json
import pathlib
import subprocess
import sys
import tempfile
import unittest

sys.path.insert(0, str(pathlib.Path(__file__).resolve().parents[1]))
import catalog_ownership  # noqa: E402

ROOT = pathlib.Path(__file__).resolve().parents[3]
FIXTURES = pathlib.Path(__file__).resolve().parent / "fixtures"
TICKETS = catalog_ownership.load_tickets(ROOT / "docs" / "spec" / "tickets.json")
L10N = "ios/Jovra/Resources/Localization"


def check(branch, changed):
    return catalog_ownership.check(branch, changed, TICKETS)


class CatalogOwnershipTests(unittest.TestCase):
    def test_pr_fixture_editing_another_areas_table_fails(self):
        pr = json.loads((FIXTURES / "pr-edits-another-areas-table.json").read_text())
        problems = check(pr["branch"], pr["changed"])
        self.assertEqual(len(problems), 1)
        self.assertIn("Home.xcstrings", problems[0])
        self.assertIn("T19", problems[0])

    def test_pr_fixture_editing_its_own_table_passes(self):
        pr = json.loads((FIXTURES / "pr-edits-its-own-table.json").read_text())
        self.assertEqual(check(pr["branch"], pr["changed"]), [])

    def test_codex_ticket_branches_keep_exact_catalog_ownership(self):
        self.assertEqual(catalog_ownership.ticket_of("codex/t23-framing-calibration"), "T23")
        self.assertEqual(check("codex/t23-framing-calibration", [f"{L10N}/Capture.Framing.xcstrings"]), [])
        problems = check("codex/t23-framing-calibration", [f"{L10N}/Home.xcstrings"])
        self.assertEqual(len(problems), 1)
        self.assertIn("belongs to T19", problems[0])
        self.assertEqual(check("codex/t06-localization", [f"{L10N}/InfoPlist.xcstrings"]), [])
        self.assertEqual(len(check("codex/core-progress", [f"{L10N}/Home.xcstrings"])), 1)
        self.assertIsNone(catalog_ownership.ticket_of("other/codex/t23-framing"))

    def test_the_most_specific_owned_area_owns_a_table(self):
        self.assertEqual(catalog_ownership.owner_of("Capture.Framing", TICKETS), "T23")
        self.assertEqual(catalog_ownership.owner_of("Capture.Framing.Assist", TICKETS), "T35")
        self.assertEqual(catalog_ownership.owner_of("Capture", TICKETS), "T17")
        self.assertEqual(catalog_ownership.owner_of("Replay.RallyOnly", TICKETS), "T33")
        self.assertEqual(catalog_ownership.owner_of("App", TICKETS), "T07")
        self.assertEqual(catalog_ownership.owner_of("DesignSystem.Components", TICKETS), "T12")
        self.assertIsNone(catalog_ownership.owner_of("InfoPlist", TICKETS))
        self.assertEqual(check("ticket/t17-capture-route-recording", [f"{L10N}/Capture.Framing.xcstrings"]),
                         [f"{L10N}/Capture.Framing.xcstrings: table Capture.Framing belongs to T23 (ios/Jovra/Features/Capture/Framing), not T17"])

    def test_the_localization_owner_may_edit_any_table(self):
        self.assertEqual(check("ticket/t06-ui-harness-l10n-plist", [f"{L10N}/Home.xcstrings", f"{L10N}/InfoPlist.xcstrings"]), [])

    def test_a_ticket_may_own_one_table_by_its_catalog_path(self):
        # W1-02: T63 (final QA: declarations) owns the InfoPlist table, the usage-string declarations, by naming
        # the catalog file. The table keeps no owning area, so no other feature ticket may edit it.
        self.assertIsNone(catalog_ownership.owner_of("InfoPlist", TICKETS))
        self.assertEqual(check("ticket/t63-release-target-hygiene", [f"{L10N}/InfoPlist.xcstrings"]), [])
        self.assertEqual(len(check("ticket/t63-release-target-hygiene", [f"{L10N}/Home.xcstrings"])), 1)
        self.assertEqual(check("ticket/t19-home-dashboard", [f"{L10N}/InfoPlist.xcstrings"]),
                         [f"{L10N}/InfoPlist.xcstrings: table InfoPlist has no owning area; only the localization owner edits it"])
        explicit = {"T90": [f"{L10N}/Home.xcstrings"], **TICKETS}
        self.assertEqual(catalog_ownership.check("ticket/t90-x", [f"{L10N}/Home.xcstrings"], explicit), [])

    def test_catalogs_outside_the_localization_folder_and_non_ticket_branches_fail(self):
        self.assertEqual(check("ticket/t19-home-dashboard", ["ios/Jovra/Features/Home/Home.xcstrings"]),
                         ["ios/Jovra/Features/Home/Home.xcstrings: String Catalogs live in ios/Jovra/Resources/Localization"])
        self.assertEqual(check("fix/typo", [f"{L10N}/Home.xcstrings"]),
                         [f"{L10N}/Home.xcstrings: branch fix/typo is not a ticket branch (ticket/tNN-slug or codex/tNN-slug), so it owns no table"])

    def test_changes_without_catalogs_always_pass(self):
        self.assertEqual(check("fix/typo", ["ios/Jovra/Features/Home/HomeView.swift"]), [])


def _git(repo, *args):
    subprocess.run(["git", "-c", "user.name=t", "-c", "user.email=t@example.invalid", *args],
                   cwd=repo, check=True, capture_output=True, text=True)


class ChangedFilesTests(unittest.TestCase):
    """changed_files must list both sides of a rename, so renaming another ticket's table is caught."""

    def test_a_renamed_catalog_reports_the_deleted_table_too(self):
        with tempfile.TemporaryDirectory() as repo:
            folder = pathlib.Path(repo) / L10N
            folder.mkdir(parents=True)
            (folder / "Home.xcstrings").write_text('{"sourceLanguage":"en","strings":{"rally":{}},"version":"1.0"}\n')
            _git(repo, "init", "-q", "-b", "main")
            _git(repo, "add", ".")
            _git(repo, "commit", "-q", "-m", "base")
            _git(repo, "checkout", "-q", "-b", "ticket/t23-framing-calibration")
            _git(repo, "mv", f"{L10N}/Home.xcstrings", f"{L10N}/Capture.Framing.xcstrings")
            _git(repo, "commit", "-q", "-m", "rename")
            changed = catalog_ownership.changed_files("main", cwd=repo)
        self.assertIn(f"{L10N}/Home.xcstrings", changed)
        self.assertIn(f"{L10N}/Capture.Framing.xcstrings", changed)
        problems = check("ticket/t23-framing-calibration", changed)
        self.assertEqual(problems, [f"{L10N}/Home.xcstrings: table Home belongs to T19 (ios/Jovra/Features/Home), not T23"])


if __name__ == "__main__":
    unittest.main()
