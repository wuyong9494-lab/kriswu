import unittest

from wumind_archive_diagnostics import categories, only_profile_mismatch


class ArchiveDiagnosticsTests(unittest.TestCase):
    mismatch = 'error: Provisioning profile "example-private-id" doesn’t include signing certificate "example-private-name".'

    def test_stale_profile_is_classified_without_names(self):
        self.assertEqual(categories([self.mismatch]), ["certificate", "provisioning", "signer not in profile"])
        self.assertTrue(only_profile_mismatch(["Build starting", self.mismatch, self.mismatch.replace("’", "'")]))

    def test_no_retry_for_other_or_mixed_failures(self):
        for message in ("error: No profiles for the application were found",
                        "error: signing certificate expired", "error: certificate limit reached",
                        "error: No signing certificate found", "error: network timed out",
                        "fatal error: another failure", "stack dump", "failed with exit code 1"):
            self.assertFalse(only_profile_mismatch([message]))
            self.assertFalse(only_profile_mismatch([self.mismatch, message]))
        self.assertFalse(only_profile_mismatch([]))

    def test_ui_diagnostic_is_location_only(self):
        line = "/private/Example/DutyHoursStyle.swift:45:7: error: synthetic sensitive input"
        self.assertEqual(categories([line]), ["DutyHoursStyle line 45 column 7"])

    def test_distribution_diagnostics_only_emit_controlled_labels(self):
        line = "error: No signing certificate Apple Distribution for private-example-team"
        self.assertEqual(categories([line]), ["certificate", "distribution identity", "signer missing"])
        self.assertEqual(categories(["/secret/AppStore+WeeklyPlanner.swift:33:4: error: private-input"]),
                         ["AppStore+WeeklyPlanner line 33 column 4"])
