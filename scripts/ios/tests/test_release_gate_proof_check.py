"""release-gate-proof-check: only a failure at the walk's placeholder detector counts as proof (W1-03)."""
import importlib.util
import pathlib
import unittest

SCRIPT = pathlib.Path(__file__).resolve().parents[1] / "release-gate-proof-check.py"
spec = importlib.util.spec_from_file_location("release_gate_proof_check", SCRIPT)
check = importlib.util.module_from_spec(spec)
spec.loader.exec_module(check)

WALK = "ReleaseReachabilityUITests/testEveryTabRootControlLeadsToARealScreen()"
DETECTED = "XCTAssertFalse failed - record › record.slot.gear shows a placeholder (placeholder.ticket) on “Racket Vault”"


def summary(passed, failures):
    return {"result": "Failed", "passedTests": passed, "failedTests": len(failures),
            "testFailures": [{"testIdentifierString": test, "failureText": text} for test, text in failures]}


class ReleaseGateProofCheckTests(unittest.TestCase):
    def test_a_single_detector_failure_with_the_other_tests_passing_is_proof(self):
        ok, _ = check.verdict(summary(2, [(WALK, DETECTED)]))
        self.assertTrue(ok)

    def test_a_harness_failure_is_not_proof(self):
        ok, lines = check.verdict(summary(1, [(WALK, "XCTAssertTrue failed - \"home.viewAll\" Button can be reached")]))
        self.assertFalse(ok)
        self.assertTrue(any("not the placeholder detector" in line for line in lines))

    def test_a_by_name_check_is_not_proof(self):
        ok, _ = check.verdict(summary(2, [(WALK, "XCTAssertFalse failed - Profile › racketVault waits for its ticket")]))
        self.assertFalse(ok)

    def test_a_detector_failure_alongside_a_harness_failure_is_not_proof(self):
        other = "ReleaseReachabilityUITests/testMatchOverviewAndReplayLeadOnlyToRealScreens()"
        ok, _ = check.verdict(summary(1, [(WALK, DETECTED), (other, "\"matchOverview.watch\" Button can be reached")]))
        self.assertFalse(ok)

    def test_no_test_executed_is_not_proof(self):
        ok, _ = check.verdict({"result": "Failed", "passedTests": 0, "failedTests": 0, "testFailures": []})
        self.assertFalse(ok)

    def test_a_detector_failure_with_no_passing_test_is_not_proof(self):
        ok, _ = check.verdict(summary(0, [(WALK, DETECTED)]))
        self.assertFalse(ok)

    def test_a_failure_in_another_class_is_not_proof(self):
        ok, _ = check.verdict(summary(2, [("JovraTests/AppPreferencesTests/testX()", DETECTED)]))
        self.assertFalse(ok)


if __name__ == "__main__":
    unittest.main()
