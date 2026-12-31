"""Offline TestFlight preflight and distribution checks with in-memory Apple responses."""
import io
import plistlib
import unittest
from unittest.mock import Mock, call, patch

import wumind_testflight as flight


class TestArchivePreflight(unittest.TestCase):
    base = "https://staging.fixture.edu/service"
    env = {
        "WUMIND_TEST_GATEWAY_URL": base + "/",
        "WUMIND_PRODUCTION_GATEWAY_URL": "https://release.fixture.edu",
        "TARGET_BUILD": "810",
    }
    health = {"service": "wumind-billing-gateway", "ok": True, "appleProductionIAPEnabled": False,
              "projectBudgetVersion": 1}
    config = {"searchConfigured": True, "appleIAPProductionEnabled": False}

    def test_project_archive_and_notes_use_the_same_release_train(self):
        root = flight.Path(__file__).resolve().parents[1]
        workflow = (root / ".github/workflows/unity-uaal-ios.yml").read_text()
        self.assertIn(f'MARKETING_VERSION: "{flight.VERSION}"', (root / "project.yml").read_text())
        self.assertIn(f'MARKETING_VERSION="{flight.VERSION}"', workflow)
        self.assertIn(f'ShiftReminder {flight.VERSION} ($NEXT_BUILD)', workflow)
        self.assertTrue((root / "scripts/wumind_testing_notes.txt").read_text().startswith(f"Yong {flight.VERSION} "))

    def test_testflight_requires_confirmed_duty_login_and_legacy_access(self):
        env = dict(self.env, WUMIND_TEST_GATEWAY_URL=flight.TEST_ORIGIN, REQUIRE_DUTY_ADMIN="true")
        def check(result):
            flight.verify_test_worker(env, Mock(side_effect=[self.health, self.config, result]))
        check(dict(organizerPolicy=flight.ENROLLED_POLICY, dutyAdmin=True))
        for mode in (flight.GATEWAY_ADMIN_POLICY, flight.ENROLLED_POLICY, None):
            for available in (None,False,"true",1):
                with self.assertRaises(flight.FlightError):
                    check(dict(organizerPolicy=mode, dutyAdmin=available))
        with self.assertRaises(flight.FlightError):
            check(dict(organizerPolicy=flight.GATEWAY_ADMIN_POLICY, dutyAdmin=True))

    def test_preflight_blocks_missing_duplicate_unpriced_or_failed_routes(self):
        def model(name, capability):
            return dict(id=name, enabled=True, capabilities=[capability], pricingStatus="priced",
                        probeStatus="unverified", pricingMode="token" if capability == "chat" else "per_unit",
                        inputPricePerMillion=1, unitPriceYuan=1)
        rows = [model(str(i), cap) for i, cap in enumerate(["chat","chat","text_to_image","video","realtime_voice"])]
        check = lambda items: flight.validate_model_catalog(dict(callableModels=items))
        self.assertEqual(check(rows)["chat"], 2)
        for invalid in [None, rows[:1], rows[1:], rows[:-1], rows + [rows[0]], []]:
            with self.assertRaises(flight.FlightError):
                check(invalid)
        for field in (dict(inputPricePerMillion=0),dict(enabled=False),dict(probeStatus="error"),
                      dict(deprecated=True),dict(pricingStatus="pending_pricing")):
            with self.assertRaises(flight.FlightError):
                check([dict(rows[0],**field)]+rows[1:])

    def test_worker_check_never_guesses_a_domain_or_prints_the_url(self):
        for url in ("", self.base, f"https://{flight.RELEASE_HOST}",
                    "https://wumind-bulling-gateway-test.fixture.edu", flight.TEST_ORIGIN + "/admin-api"):
            fetch = Mock()
            with self.subTest(url=url), self.assertRaises(flight.FlightError) as error:
                flight.verify_test_worker(dict(self.env, WUMIND_TEST_GATEWAY_URL=url), fetch)
            if url:
                self.assertNotIn(url, str(error.exception))
            fetch.assert_not_called()
        env = dict(self.env, WUMIND_TEST_GATEWAY_URL=flight.TEST_ORIGIN)
        fetch = Mock(side_effect=[self.health, self.config, {"organizerPolicy": "enrolled-v1"}])
        flight.verify_test_worker(env, fetch)
        self.assertEqual(fetch.call_count, 3)
        for invalid in [{}, {"organizerPolicy":"unavailable"}]:
            with self.assertRaisesRegex(flight.FlightError, "organizer"):
                flight.verify_test_worker(env, Mock(side_effect=[self.health, self.config, invalid]))

    def test_verified_origin_belongs_only_to_testing(self):
        project = (flight.Path(__file__).resolve().parents[1] / "project.yml").read_text()
        self.assertEqual(project.count(flight.TEST_ORIGIN), 1)
        self.assertEqual(project.count(flight.WECHAT_URL), 1)
        testing = project.split("        Testing:\n", 1)[1].split("        Release:\n", 1)[0]
        self.assertIn(f'DUTY_HOURS_WECHAT_URL: "{flight.WECHAT_URL}"', testing)
        self.assertIn(f'WUMIND_TEST_GATEWAY_URL: "{flight.TEST_ORIGIN}"', testing)

    def test_gateway_admin_policy_requires_unauthenticated_401_without_redirect(self):
        env = dict(self.env, WUMIND_TEST_GATEWAY_URL=flight.TEST_ORIGIN)
        url = flight.TEST_ORIGIN + "/v1/hours/access"
        def check(mode=flight.GATEWAY_ADMIN_POLICY, expected=None):
            fetch = Mock(side_effect=[self.health, self.config, {"organizerPolicy": mode}])
            flight.verify_test_worker(env, fetch, expected)
        with patch.object(flight.urllib.request, "build_opener") as build:
            opener = build.return_value
            for denied in (403, 404, 302, 503):
                opener.open.side_effect = flight.urllib.error.HTTPError(url, denied, "", {}, None)
                with self.subTest(status=denied), self.assertRaises(flight.FlightError):
                    check()
            opener.open.side_effect = None
            with self.assertRaises(flight.FlightError):
                check()
            opener.open.side_effect = flight.urllib.error.HTTPError(url + "/", 401, "", {}, None)
            with self.assertRaises(flight.FlightError):
                check()
            opener.open.side_effect = flight.urllib.error.HTTPError(url, 401, "", {}, None)
            check()
            self.assertIs(build.call_args.args[0], flight.NoRedirect)
            request = opener.open.call_args.args[0]
            self.assertEqual((request.full_url, request.get_method(), request.data), (url, "POST", b"{}"))
            self.assertFalse(request.has_header("Authorization"))
            self.assertFalse(request.has_header("Cookie"))
            build.reset_mock()
            for mode, expected in (("unknown", None), (None, None), ("gateway-admin-v1", "enrolled-v1"),
                                   ("enrolled-v1", "gateway-admin-v1")):
                with self.subTest(policy=mode), self.assertRaisesRegex(flight.FlightError, "organizer"):
                    check(mode, expected)
            build.assert_not_called()

    def test_probe_has_explicit_headers_and_only_reports_the_failure_stage_and_status(self):
        url = flight.TEST_ORIGIN + "/v1/health"
        with patch.object(flight.urllib.request, "build_opener") as build:
            opener = build.return_value
            opener.open.side_effect = flight.urllib.error.HTTPError(url, 404, "private detail", {}, None)
            with self.assertRaises(flight.FlightError) as failure:
                flight.read_json(url)
            request = opener.open.call_args.args[0]
            self.assertEqual(request.full_url, url)
            self.assertEqual(request.get_header("Accept"), "application/json")
            self.assertEqual(request.get_header("User-agent"), "WuMind-Testing-Preflight/1.0")
            self.assertEqual(str(failure.exception), "Failed to read the test health endpoint (HTTP 404).")
            with self.assertRaisesRegex(flight.FlightError, r"hours organizer policy endpoint \(HTTP 404\)"):
                flight.read_json(flight.TEST_ORIGIN + "/v1/hours/ready")

    def test_wechat_trial_is_only_compiled_in_testing(self):
        project = (flight.Path(__file__).resolve().parents[1] / "project.yml").read_text()
        self.assertEqual(project.count("HOURS_CLOUDBASE_TRIAL"), 1)
        testing = project.split("        Testing:\n", 1)[1].split("        Release:\n", 1)[0]
        self.assertIn("HOURS_CLOUDBASE_TRIAL", testing)
        self.assertNotIn("app.tcloudbase.com", project.replace(testing, ""))
        self.assertIn(flight.WECHAT_URL, testing)

    def test_only_an_independent_test_api_can_be_probed(self):
        self.assertEqual(flight.testing_url(self.env), self.base)
        for url in ("", "http://staging.fixture.edu", "https://dash.cloudflare.com/workers/edit",
                    "https://127.0.0.1", "https://192.0.2.8", "https://[::1]", "https://worker.internal",
                    "https://RELEASE.fixture.edu:443/different/path", f"https://{flight.RELEASE_HOST}/test",
                    self.base + "?q=1", self.base + "/../workers", self.base + "/admin"):
            fetch = Mock()
            with self.subTest(url=url), self.assertRaises(flight.FlightError):
                flight.check_gateway(dict(self.env, WUMIND_TEST_GATEWAY_URL=url), fetch)
            fetch.assert_not_called()
        with self.assertRaises(flight.FlightError):
            flight.NoRedirect().redirect_request(None, None, 302, "", {}, self.base)

    def test_gateway_requires_budgets_search_and_nonproduction_payments(self):
        fetch = Mock(side_effect=[self.health, self.config])
        flight.check_gateway(self.env, fetch)
        self.assertEqual(fetch.call_args_list, [call(self.base + "/v1/health"),
                                               call(self.base + "/v1/public/config")])
        for field, value in (("service", "different"), ("ok", False), ("projectBudgetVersion", 0),
                             ("projectBudgetVersion", True), ("projectBudgetVersion", 1.0), ("projectBudgetVersion", "1"),
                             ("appleProductionIAPEnabled", True), ("searchConfigured", False),
                             ("appleIAPProductionEnabled", True)):
            health, config = dict(self.health), dict(self.config)
            changed = health if field in health else config
            for replacement in (value, None):
                if replacement is None:
                    del changed[field]
                else:
                    changed[field] = replacement
                with self.subTest(field=field, value=replacement), self.assertRaises(flight.FlightError):
                    flight.check_gateway(self.env, Mock(side_effect=[health, config]))

    def test_invalid_build_numbers_abort_before_archive_access(self):
        with patch.object(flight.Path, "open") as open_plist:
            for build in ("", "0", "0810", "8.10", "810\n"):
                with self.subTest(build=build), self.assertRaises(flight.FlightError):
                    flight.check_archive(dict(self.env, TARGET_BUILD=build), "Memory.app/Info.plist")
            open_plist.assert_not_called()

    def test_signed_plist_matches_the_entire_target(self):
        info = {"CFBundleIdentifier": "com.kriswu.shiftreminder", "CFBundleShortVersionString": "2.0",
                "DefaultSiteURL": "https://cgtelemetrymobile.jl1.cn/duty/",
                "CFBundleVersion": "810", "WuMindGatewayURL": self.base}

        def check(plist, env=self.env):
            with patch.object(flight.Path, "open", return_value=io.BytesIO(plistlib.dumps(plist))):
                flight.check_archive(env, "Memory.app/Info.plist")

        check(info)
        testing = dict(self.env, WUMIND_TEST_GATEWAY_URL=flight.TEST_ORIGIN)
        actual = dict(info, WuMindGatewayURL=flight.TEST_ORIGIN)
        check(dict(actual, DutyHoursWeChatURL=flight.WECHAT_URL), testing)
        for invalid in ("", flight.WECHAT_URL+"/", flight.TEST_ORIGIN):
            with self.assertRaises(flight.FlightError):
                check(dict(actual, DutyHoursWeChatURL=invalid), testing)
        pinned = dict(self.env, GITHUB_SHA="a" * 40)
        check(dict(info, ArenaCommitSHA=pinned["GITHUB_SHA"]), pinned)
        for plist in (info, dict(info, ArenaCommitSHA="b" * 40)):
            with self.subTest(sha=plist.get("ArenaCommitSHA")), self.assertRaises(flight.FlightError):
                check(plist, pinned)
        for field, value in (("CFBundleIdentifier", "other.app"), ("CFBundleShortVersionString", "1.1"),
                             ("DefaultSiteURL", "https://cgtelemetrymobile.jl1.cn/"),
                             ("WuMindGatewayURL", 1),
                             ("CFBundleVersion", "811"), ("WuMindGatewayURL", self.env["WUMIND_PRODUCTION_GATEWAY_URL"])):
            with self.subTest(field=field), self.assertRaises(flight.FlightError):
                check({**info, field: value})
            with self.subTest(missing=field), self.assertRaises(flight.FlightError):
                check({k: v for k, v in info.items() if k != field})


class TestAppleDelivery(unittest.TestCase):
    staff = {"id": "staff", "attributes": {"isInternalGroup": True, "hasAccessToAllBuilds": True}}
    testers = {"id": "testers", "attributes": {"isInternalGroup": False}}
    attrs = {"version": "810", "expired": False, "processingState": "VALID"}
    build = {"id": "target", "attributes": attrs,
             "relationships": {"preReleaseVersion": {"data": {"id": "ios", "type": "preReleaseVersions"}}}}
    ios = {"id": "ios", "type": "preReleaseVersions", "attributes": {"version": "2.0", "platform": "IOS"}}
    linked = {"data": [dict(staff, type="betaGroups"), dict(testers, type="betaGroups")]}

    def test_only_unique_ios_version_matches(self):
        for options in ({"platform": "MAC_OS"}, {"version": "1.1"}):
            other = dict(self.ios, attributes={**self.ios["attributes"], **options})
            asc = Mock(return_value={"data": [self.build], "included": [other]})
            self.assertIsNone(flight.find_build(asc, "app", "810"))
        asc = Mock(return_value={"data": [self.build], "included": [self.ios]})
        self.assertEqual(flight.find_build(asc, "app", "810"), self.build)
        asc.assert_called_once_with("GET", "/v1/builds?filter[app]=app&filter[version]=810&include=preReleaseVersion&limit=200")
        with self.assertRaises(flight.FlightError):
            flight.find_build(asc, "app", "810&other=1")
        self.assertEqual(asc.call_count, 1)

    def test_no_guessing_on_missing_or_ambiguous_evidence(self):
        processing = dict(self.build, attributes=dict(self.attrs, processingState="PROCESSING"))
        self.assertIsNone(flight.find_build(Mock(return_value={"data": [processing]}), "app", "810"))
        page = {"data": [self.build], "included": [self.ios]}
        expired = dict(self.build, attributes=dict(self.attrs, expired=True))
        for response in (dict(page, data=[expired]), dict(page, included=[]), dict(page, links={"next": "more"}),
                         dict(page, data=[self.build, dict(self.build, id="another")])):
            with self.subTest(response=response), self.assertRaises(flight.FlightError):
                flight.find_build(Mock(return_value=response), "app", "810")

    def test_both_distinct_group_types_required(self):
        page = {"data": [self.staff, self.testers]}
        asc = Mock(return_value=page)
        self.assertEqual(flight.beta_groups(asc, "app"), ([self.staff], [self.testers]))
        asc.assert_called_once_with("GET", "/v1/apps/app/betaGroups?limit=200")
        for groups in ([], [self.staff], [self.testers], [self.staff, self.testers, self.staff],
                       [self.staff, self.testers, {"id": "unknown", "attributes": {}}]):
            with self.subTest(groups=groups), self.assertRaises(flight.FlightError):
                flight.beta_groups(Mock(return_value={"data": groups}), "app")
        with self.assertRaises(flight.FlightError):
            flight.beta_groups(Mock(return_value=dict(page, links={"next": "more"})), "app")

    def status(self, asc, external="IN_BETA_TESTING", internal="IN_BETA_TESTING", attrs=None):
        return flight.delivery_status(asc, "target", [self.staff], [self.testers], attrs or self.attrs,
                                      {"internalBuildState": internal, "externalBuildState": external})

    def test_review_and_approval_are_distinct_from_availability(self):
        for state, expected in (("IN_BETA_TESTING", "Internal and external testing active"),
                                ("WAITING_FOR_BETA_REVIEW", "Internal testing active. External review pending"),
                                ("IN_BETA_REVIEW", "Internal testing active. External review pending"),
                                ("BETA_APPROVED", "Internal testing active. External review approved, availability unconfirmed")):
            with self.subTest(state=state):
                asc = Mock(return_value=self.linked)
                self.assertEqual(self.status(asc, state), expected)
                asc.assert_called_once_with("GET", "/v1/betaGroups?filter[builds]=target&limit=200")

    def test_every_group_must_be_confirmed_for_the_exact_build(self):
        for response in (dict(self.linked, links={"next": "more"}), {"data": []},
                         {"data": self.linked["data"][:1]}, {"data": self.linked["data"][1:]}):
            with self.subTest(response=response), self.assertRaises(flight.FlightError):
                self.status(Mock(return_value=response))

    def test_unready_or_expired_build_is_not_delivered(self):
        for options in ({"external": "REJECTED"}, {"internal": "PROCESSING"}, {"external": None},
                        {"attrs": dict(self.attrs, expired=True)}, {"attrs": dict(self.attrs, processingState="FAILED")}):
            with self.subTest(options=options), self.assertRaises(flight.FlightError):
                self.status(Mock(return_value=self.linked), **options)


if __name__ == "__main__":
    unittest.main()
