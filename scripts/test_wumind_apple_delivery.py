"""Drive the delivery flow with an in-memory Apple server. Never load signing material."""
import json
from pathlib import Path
import tempfile
import unittest
from unittest.mock import Mock, patch

import wumind_apple_delivery as delivery
from wumind_testflight import FlightError


class FakeApple:
    def __init__(self):
        self.build = {"id": "bid", "attributes": {"version": "810", "processingState": "VALID", "expired": False},
                      "relationships": {"preReleaseVersion": {"data": {"id": "ios"}}}}
        self.groups = [{"id": "a", "attributes": {"isInternalGroup": True}},
                       {"id": "b", "attributes": {"isInternalGroup": False}}]
        self.linked = set()
        self.state = "READY_FOR_BETA_SUBMISSION"
        self.review = None
        self.notes = []
        self.writes = []
        self.drop_membership = False
        self.review_timeout = False

    def __call__(self, method, path, body=None):
        if method != "GET":
            self.writes.append((method, path))
            if path == "/v1/betaBuildLocalizations":
                self.notes.append(dict(body["data"], id="translation"))
            elif path.startswith("/v1/betaGroups/"):
                assert body["data"] == [{"id": "bid", "type": "builds"}]
                if not self.drop_membership:
                    self.linked.add(path.split("/")[3])
            elif path == "/v1/betaAppReviewSubmissions":
                assert self.linked == {"a", "b"}
                self.review = {"id": "submission"}
                self.state = "WAITING_FOR_BETA_REVIEW"
                if self.review_timeout:
                    raise TimeoutError()
            else:
                raise AssertionError(path)
            return {}
        if path.startswith("/v1/apps?"):
            return {"data": [{"id": "app", "attributes": {"bundleId": delivery.BUNDLE}}]}
        if path == "/v1/apps/app/betaGroups?limit=200":
            return {"data": self.groups}
        if path.startswith("/v1/builds?"):
            return {"data": [self.build], "included": [{"type": "preReleaseVersions", "id": "ios",
                    "attributes": {"version": delivery.VERSION, "platform": "IOS"}}]}
        if path == "/v1/betaGroups?filter[builds]=bid&limit=200":
            return {"data": [g for g in self.groups if g["id"] in self.linked]}
        if path == "/v1/builds/bid":
            return {"data": self.build}
        if path == "/v1/builds/bid/betaBuildLocalizations?limit=200":
            return {"data": self.notes}
        if path == "/v1/builds/bid/betaAppReviewSubmission":
            return {"data": self.review}
        if path == "/v1/builds/bid/buildBetaDetail":
            return {"data": {"id": "detail", "attributes": {"internalBuildState": "IN_BETA_TESTING",
                                                             "externalBuildState": self.state}}}
        raise AssertionError(path)


class DeliveryTests(unittest.TestCase):
    def setUp(self):
        self.server = FakeApple()
        self.env = {"TARGET_BUILD": "810", "WUMIND_TEST_GATEWAY_URL": "https://staging.fixture.edu",
                    "GITHUB_SHA": "c" * 40}

    def send(self):
        return delivery.distribute(self.server, "app", "810", "notes", sleep=lambda _: None)

    def test_recovery_does_not_duplicate_review_or_group_changes(self):
        self.assertIn("External review pending", self.send())
        self.assertEqual(len(self.server.writes), 4)
        self.server.writes.clear()
        self.assertIn("External review pending", self.send())
        self.server.state = "IN_BETA_TESTING"
        self.assertIn("Internal and external testing active", self.send())
        self.assertEqual(self.server.writes, [])

    def test_no_repeat_on_ambiguous_review(self):
        self.server.review_timeout = True
        with self.assertRaises(TimeoutError):
            self.send()
        self.assertIn("External review pending", self.send())
        self.assertEqual(self.server.writes.count(("POST", "/v1/betaAppReviewSubmissions")), 1)

    def test_missing_group_fails_before_writes(self):
        self.server.groups.pop()
        with self.assertRaises(FlightError):
            self.send()
        self.assertFalse(self.server.writes)

    def test_no_review_on_unconfirmed_link(self):
        self.server.drop_membership = True
        with self.assertRaises(FlightError):
            self.send()
        self.assertIsNone(self.server.review)
        self.assertEqual(len(self.server.writes), 3)

    def test_development_summary_requests_only_non_secret_fields(self):
        from unittest.mock import patch
        result = {"data": [{"id": "ignored", "attributes": {
            "certificateType": "DEVELOPMENT", "expirationDate": day + "T00:00:00Z"
        }} for day in ("2019-01-01", "2099-03-01", "2099-02-01")]}
        def signer(method, path):
            self.assertEqual(method, "GET")
            self.assertEqual(path, "/v1/certificates?filter[certificateType]=DEVELOPMENT,IOS_DEVELOPMENT"
                                   "&fields[certificates]=certificateType,expirationDate&limit=200")
            return result
        with patch("builtins.print") as write:
            delivery.development_inventory(signer)
        write.assert_any_call("Unexpired development certificates: 2. Earliest UTC expiry: 2099-02-01.")
        write.assert_any_call("Latest development expiries UTC: 2099-03-01T00:00:00Z, 2099-02-01T00:00:00Z")
        self.assertEqual(write.call_count, 2)

    def test_crash_summary_only_reports_known_categories_for_one_build(self):
        def read(method, path):
            self.assertEqual(method, "GET")
            if "betaFeedbackCrashSubmissions?" in path:
                self.assertIn("filter[build]=bid",path)
                self.assertNotIn("tester",path)
                return {"data":[{"id":"example", "relationships":{"build":{"data":{"id":"bid"}}}}]}
            if "/crashLog?" in path:
                return {"data":{"attributes":{"logText":"SIGABRT\nThread 0 Crashed:\n0 MapKit PrivateDetails\n\n"}}}
            return self.server(method,path)
        with patch("builtins.print") as out:
            delivery.main("inspect",dict(self.env,TARGET_BUILD="crash-summary-810"),read)
        self.assertIn("MapKit",str(out.call_args_list))
        self.assertNotIn("PrivateDetails",str(out.call_args_list))
        self.assertFalse(self.server.writes)

    def test_unconfirmed_upload_and_inspection_are_read_only(self):
        with patch("builtins.print"), patch.object(delivery.time, "sleep"):
            for target in ("810", "inspect"):
                delivery.main("inspect", dict(self.env, TARGET_BUILD=target), self.server)
            with self.assertRaises(FlightError):
                delivery.main("unconfirmed", self.env, self.server)
        self.assertFalse(self.server.writes)

    def test_recent_builds_use_the_actual_version_and_exact_groups(self):
        self.server.build["attributes"]["minOsVersion"] = "16.2"
        def read(method, path):
            self.assertEqual(method, "GET")
            if path.startswith("/v1/betaGroups?"):
                return {"data": [{"id": "a"}, {"id": "different-external-group"}]}
            page = self.server(method, path)
            if path.startswith("/v1/builds?"):
                self.assertIn("include=preReleaseVersion", path)
                page["included"][0]["attributes"]["version"] = "1.3"
            return page
        with patch("builtins.print") as output:
            delivery.inspect(read, "app", "inspect")
        result = json.loads(output.call_args.args[0])
        self.assertEqual((result["version"], result["minOS"], result["groups"]), ("1.3", "16.2", 2))
        self.assertTrue(result["allInternal"])
        self.assertFalse(result["allExternal"])
        self.assertFalse(result["exactGroups"])
        self.assertNotIn("different-external-group", output.call_args.args[0])

    def test_original_receipt_required_before_any_distribution_call(self):
        with tempfile.TemporaryDirectory() as dest:
            path = Path(dest, "testing-receipt", "testing-receipt.json")
            path.parent.mkdir()
            path.write_text(json.dumps(delivery.receipt(self.env)))
            delivery.verify_receipt(self.env, path)
            server = Mock()
            for change in ({"TARGET_BUILD": "811"}, {"GITHUB_SHA": "b" * 40},
                           {"WUMIND_TEST_GATEWAY_URL": "https://separate.fixture.edu"}):
                with self.subTest(change=change), self.assertRaises(FlightError):
                    delivery.main("distribute", dict(self.env, RUNNER_TEMP=dest, **change), server)
            server.assert_not_called()

    def test_metadata_recovery_still_requires_identical_app_and_receipt(self):
        env = dict(self.env, GITHUB_ACTIONS="true", GITHUB_EVENT_NAME="workflow_dispatch",
                   GITHUB_REPOSITORY="wuyong9494-lab/kriswu",
                   GITHUB_REF="refs/heads/codex/yong-reliability-review", GITHUB_SHA="a" * 40)
        with tempfile.TemporaryDirectory() as dest, patch.object(delivery.subprocess, "run") as call:
            proof = Path(dest, "testing-receipt.json")
            proof.write_text(json.dumps(delivery.receipt(self.env)))
            for change in ({"TARGET_BUILD": "811"}, {"GITHUB_REF": "refs/heads/main"},
                           {"WUMIND_TEST_GATEWAY_URL": "https://separate.fixture.edu"},
                           {"TF_UPLOAD_RESULT": "distribute"}):
                with self.assertRaises(FlightError):
                    delivery.verify_receipt(dict(env, **change), proof)
            call.assert_not_called()
            delta = b"scripts/wumind_testing_notes.txt\0scripts/wumind_apple_delivery.py\0"
            for other in (b"App/ShiftApp.swift", b"project.yml", b"scripts/wumind_distribution.py",
                          b".github/workflows/unity-uaal-ios.yml", b"Services/DutyTestPush/server.mjs"):
                call.side_effect = [Mock(stdout=b"a"*40), Mock(stdout=b""), Mock(stdout=delta+other+b"\0")]
                with self.assertRaises(FlightError):
                    delivery.verify_receipt(env, proof)
            call.side_effect = [Mock(stdout=b"a"*40), Mock(stdout=b""), Mock(stdout=delta)]
            delivery.verify_receipt(env, proof)
            self.assertIn(self.env["GITHUB_SHA"], call.call_args.args[0])

    def test_malformed_or_wrong_build_before_mutation(self):
        for state in ("BETA_REJECTED", "EXPIRED", "PROCESSING_EXCEPTION", "NOT_APPLICABLE", "PROCESSING"):
            self.server.state = state
            with self.subTest(state=state), self.assertRaises(FlightError):
                self.send()
        self.assertFalse(self.server.writes)

    def test_allocation_and_validation_are_read_only(self):
        self.assertEqual(delivery.next_build(self.server, delivery.get_app(self.server)), "811")
        self.assertFalse(self.server.writes)


if __name__ == "__main__":
    unittest.main()
