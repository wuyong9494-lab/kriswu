import os
import unittest
from unittest.mock import patch

import wumind_apple_delivery as delivery
import wumind_distribution as signing


class PushSigningTests(unittest.TestCase):
    def setUp(self):
        self.ids = [{"type": "bundleIds", "id": "TEST01",
                     "attributes": {"platform": "IOS", "identifier": signing.BUNDLE}}]
        self.flags = [{"type": "bundleIdCapabilities", "attributes": {"capabilityType": "PUSH_NOTIFICATIONS"}}]

    def apple(self, method, path):
        self.assertEqual(method, "GET")
        if path == "/v1/bundleIds?filter[identifier]=" + signing.BUNDLE + "&limit=2":
            return {"data": self.ids}
        self.assertEqual(path, "/v1/bundleIds/TEST01/bundleIdCapabilities?limit=200")
        return {"data": self.flags}

    def test_requires_enabled_and_unique_apple_match(self):
        self.assertTrue(delivery.has_test_push(self.apple))
        self.ids *= 2
        self.assertFalse(delivery.has_test_push(self.apple))
        self.ids.pop()
        self.flags[0]["attributes"]["enabled"] = False
        self.assertFalse(delivery.has_test_push(self.apple))
        self.flags.clear()
        self.assertFalse(delivery.has_test_push(self.apple))

    def test_mismatch_and_outages_cannot_enable_push(self):
        self.ids[0]["attributes"]["identifier"] += ".widget"
        self.assertFalse(delivery.has_test_push(self.apple))
        self.assertFalse(delivery.has_test_push(lambda *args: None))

        def offline(*args):
            raise TimeoutError()
        self.assertFalse(delivery.has_test_push(offline))

    @patch.dict(os.environ, {"GITHUB_REF": "refs/heads/codex/yong-reliability-review",
                            "GITHUB_ACTIONS": "true", "DUTY_TEST_APNS_ENABLED": "1"})
    def test_only_testing_app_can_request_distribution_push(self):
        self.assertTrue(signing.signed_test_push(signing.BUNDLE))
        self.assertFalse(signing.signed_test_push(signing.BUNDLE + ".widget"))
        values = {"com.apple.security.application-groups": [signing.GROUP],
                  "application-identifier": "TEAM." + signing.BUNDLE,
                  "com.apple.developer.team-identifier": "TEAM",
                  **{item: True for item in signing.CAPABILITIES}}
        with self.assertRaises(signing.FlightError):
            signing.check_permissions(values, signing.BUNDLE, "TEAM")
        values["aps-environment"] = "production"
        signing.check_permissions(values, signing.BUNDLE, "TEAM")
        os.environ["GITHUB_REF"] = "refs/heads/main"
        self.assertFalse(signing.signed_test_push(signing.BUNDLE))
