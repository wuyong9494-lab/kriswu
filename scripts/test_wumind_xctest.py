"""Offline tests for the simulator test plan and xcresult report."""
from pathlib import Path
import unittest

from wumind_xctest import outcomes, select_device, selectors_for


class SimulatorEvidenceTests(unittest.TestCase):
    root = Path(__file__).resolve().parents[1] / "Tests"
    case = "FixtureTests/testClip"

    def test_picks_available_device_and_orders_runtimes_numerically(self):
        def device(name, active=True):
            return {"name": name, "isAvailable": active, "udid": name}
        catalog = {"devices": {
            "runtime.iOS-26-9": [device("iPhone 16e")],
            "runtime.iOS-26-10": [device("iPhone 17 Pro Max"), device("iPhone 17"), device("iPad Pro 11-inch")],
            "runtime.iOS-27-0": [device("iPhone 18", False)],
            "runtime.tvOS-27-0": [device("iPhone 18")],
        }}
        self.assertEqual(select_device(catalog, "iPhone")[2], "iPhone 17")
        self.assertEqual(select_device(catalog, "iPad")[2], "iPad Pro 11-inch")
        with self.assertRaises(ValueError):
            select_device({"devices": {}}, "iPad")

    def test_invalid_selector_and_missing_target_do_not_pass(self):
        for target, selectors in [("SiteTests", []), ("ArenaFlowTests", ["MissingTests"]),
                                  ("SiteTests", ["WuMindLiveAcceptanceTests/testNonexistent"]),
                                  ("SiteTests", ["DeepSeekChatNavigationTests"])]:
            with self.subTest(target=target, selectors=selectors), self.assertRaises(ValueError):
                selectors_for(target, selectors, self.root)

    def test_release_live_and_archive_tests_are_selected(self):
        names = selectors_for("SiteTests", ["YongLiveCallLifecycleTests", "YongEditingPackageTests"], self.root)
        self.assertIn("YongEditingPackageTests/testEditingArchiveIncludesCurrentMediaTimelineAndCaptions", names)
        self.assertIn("YongLiveCallLifecycleTests/testThreeInterruptionsTruncatePlayedAudioAndDropLatePackets", names)
        self.assertGreaterEqual(len(names), 5)

    def result(self, states, bundle="SiteTests", qualified=True):
        leaves = [{"name": "testClip()", "nodeType": "Test Case", "result": state} for state in states]
        if qualified:
            for leaf in leaves:
                leaf["nodeIdentifier"] = "SiteTests.FixtureTests/testClip()"
        root = {"testNodes": [{"name": bundle + ".xctest", "nodeType": "Unit test bundle", "children": [
            {"name": "FixtureTests", "nodeType": "Test Suite", "children": leaves}]}]}
        return outcomes(root, "SiteTests", {self.case})[self.case]

    def test_class_and_qualified_method_identifiers(self):
        for qualified in (True, False):
            self.assertEqual(self.result(["Passed"], qualified=qualified), "passed")

    def test_skips_wrong_target_and_incomplete_reports_remain_unverified(self):
        self.assertEqual(self.result(["Skipped"]), "skipped")
        self.assertEqual(self.result(["Failed", "Passed"]), "not passed")
        self.assertEqual(self.result(["Passed"], bundle="OtherTests"), "missing")
        self.assertEqual(self.result([]), "missing")
        self.assertEqual(outcomes({}, "SiteTests", {self.case})[self.case], "missing")
        other = "FixtureTests/testNeverRan"
        case = {"nodeIdentifier": self.case, "nodeType": "Test Case", "result": "Passed"}
        self.assertEqual(outcomes({"testNodes": [case]}, "SiteTests", {self.case, other}),
                         {self.case: "passed", other: "missing"})


if __name__ == "__main__":
    unittest.main()
