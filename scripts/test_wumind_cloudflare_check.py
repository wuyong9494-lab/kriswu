"""Offline checks for Cloudflare routing and D1 isolation before any Worker request."""
from types import SimpleNamespace as Record
import unittest
from unittest.mock import Mock, patch
from uuid import UUID

from wumind_cloudflare_check import FlightError, TEST, LIVE, RELEASE_HOST, check_request, inspect, search_state, search_providers, status_message


class CloudflareMetadataTests(unittest.TestCase):
    def setUp(self):
        self.api = Mock()
        self.api.accounts.list.return_value = Record(result=[Record(id="a"*32)], result_info=Record(total_count=1))
        self.domain = RELEASE_HOST.split(".")[1]
        self.api.workers.subdomains.get.return_value = Record(subdomain=self.domain)
        self.scripts = self.api.workers.scripts
        self.scripts.list.return_value = Record(result=[Record(id=TEST), Record(id=LIVE)])
        self.scripts.subdomain.get.return_value = Record(enabled=True)
        self.scripts.deployments.list.return_value = Record(result=Record(deployments=[{"versions":[{"percentage":100}]}]))
        self.prod = Record(type="d1", name="DB", database_id=str(UUID(int=1)))
        self.test = Record(type="d1", name="DB", database_id=str(UUID(int=2)))
        self.bindings = [self.test]
        self.scripts.script_and_version_settings.get.side_effect = lambda script, **_: Record(
            bindings=self.bindings if script == TEST else [self.prod])
        self.api.d1.database.get.side_effect = lambda key, **_: Record(
            uuid=key, name="production-db" if key == self.prod.database_id else "separate-test")

    def test_gets_only_a_verified_account_subdomain_and_independent_database(self):
        self.assertEqual(inspect(self.api, {}), f"https://{TEST}.{self.domain}.workers.dev")
        self.assertEqual(self.api.d1.database.get.call_count, 2)
        self.api.d1.database.query.assert_not_called()
        self.scripts.secrets.list.assert_not_called()

    def test_shared_or_extra_database_blocks(self):
        for bindings in ([self.prod], [self.test, self.prod], [], [self.test, Record(type="service")]):
            with self.subTest(count=len(bindings)), self.assertRaises(FlightError):
                self.bindings = bindings
                inspect(self.api, {})

    def test_only_search_binding_presence_reported_and_plaintext_refused(self):
        binding = Record(type="secret_text", name="BRAVE_SEARCH_API_KEY")
        with patch("builtins.print") as report:
            inspect(self.api, {})
            report.assert_any_call("Cloudflare check test search secret binding", "missing")
            self.bindings.append(binding)
            inspect(self.api, {})
            report.assert_any_call("Cloudflare check test search secret binding", "present")
            self.assertNotIn(binding.name, str(report.call_args_list))
            binding.type = "plain_text"
            with self.assertRaises(FlightError):
                inspect(self.api, {})

    def test_bounded_inspection_does_not_disclose_values_or_names(self):
        ids = [str(UUID(int=n+10)) for n in range(13)]
        self.scripts.deployments.list.return_value.result.deployments[0]["versions"][0]["version_id"] = ids[0]
        self.scripts.versions.list.return_value.result.items = [Record(id=v) for v in ids]
        def data(path, **kwargs):
            version = path.split("/")[-1]
            entries = [] if version == ids[0] else [
                {"name": "TAVILY_API_KEY", "type": "secret_text", "text": "never print this"}]
            return {"result": {"id": version, "resources": {"bindings": entries}}}
        self.api.get.side_effect = data
        inspect(self.api, {})
        self.scripts.versions.list.assert_not_called()
        with patch("builtins.print") as report:
            inspect(self.api, {"INSPECT_SEARCH_BINDINGS": "true"})
            report.assert_any_call("Cloudflare check active test version search:", "absent")
            report.assert_any_call("Cloudflare check other test versions:", 9, {"recognized": 9})
            for private in ["never print this", "TAVILY_API_KEY", *ids]:
                self.assertNotIn(private, str(report.call_args_list))
        self.assertEqual(self.api.get.call_count, 10)
        self.assertTrue(all("/" + TEST + "/versions/" in c.args[0] for c in self.api.get.call_args_list))
        self.scripts.secrets.list.assert_not_called()
        self.api.d1.database.query.assert_not_called()

    def test_optional_report_only_contains_allowlisted_service_labels(self):
        bindings = {("TAVILY_API_KEY", "secret_text"), ("BRAVE_SEARCH_API_KEY", "plain_text"),
                    ("SERPER_API_KEY", "secret_text"), ("UNRELATED", "secret_text")}
        self.assertEqual(search_providers(bindings), ["Tavily", "Serper"])
        self.assertEqual(search_providers({("BRAVE_SEARCH_API_KEY", "secret_text")}), ["Brave Search"])
        self.assertEqual(search_providers(set()), [])

    def test_search_typo_is_distinct_from_missing_or_non_secret(self):
        self.assertEqual(search_state([("BRAVE_API_KEY", "secret_text")]), "unrecognized search-related name")
        self.assertEqual(search_state([("SERPER_API_KEY", "plain_text")]), "unexpected binding type")
        self.assertEqual(search_state([("AIHUBMIX_API_KEY", "secret_text")]), "absent")

    def test_disabled_or_conflicting_route_never_reaches_d1(self):
        with self.assertRaises(FlightError):
            inspect(self.api, {"WUMIND_PRODUCTION_GATEWAY_URL": f"https://{TEST}.{self.domain}.workers.dev"})
        self.scripts.subdomain.get.return_value.enabled = False
        with self.assertRaises(FlightError):
            inspect(self.api, {})
        self.api.d1.database.get.assert_not_called()

    def test_split_traffic_and_unknown_d1_are_rejected(self):
        versions = self.scripts.deployments.list.return_value.result.deployments[0]["versions"]
        versions[0]["percentage"] = 90
        with self.assertRaises(FlightError):
            inspect(self.api, {})
        versions[0]["percentage"] = 100
        self.test.database_id = None
        with self.assertRaises(FlightError):
            inspect(self.api, {})

    def test_distinct_ids_alone_do_not_establish_purpose(self):
        for live, test in [("db-test", "other-test"), ("primary", "wumind-billing-db"),
                           ("primary", "other"), ("db-test", "primary")]:
            self.api.d1.database.get.side_effect = lambda key, **_: Record(
                uuid=key, name=live if key == self.prod.database_id else test)
            with self.subTest(live=live, test=test), self.assertRaises(FlightError):
                inspect(self.api, {})

    def test_namesake_workers_in_unrelated_account_are_rejected(self):
        self.api.workers.subdomains.get.return_value.subdomain = "unrelated"
        with self.assertRaises(FlightError):
            inspect(self.api, {})

    def test_ambiguous_account_stops_before_worker_selection(self):
        self.api.accounts.list.return_value.result_info.total_count = 2
        with self.assertRaises(FlightError):
            inspect(self.api, {})
        self.scripts.subdomain.get.assert_not_called()

    def test_client_can_only_get_account_and_binding_metadata(self):
        prefix = "/client/v4/accounts/" + "a" * 32
        script = prefix + "/workers/scripts/" + TEST
        url = Record(scheme="https", host="api.cloudflare.com", path=script + "/settings")
        check_request(Record(method="GET", url=url))
        for method in ["POST", "PUT", "PATCH", "DELETE"]:
            with self.assertRaises(FlightError):
                check_request(Record(method=method, url=url))
        for path in [script, script + "/secrets", prefix + "/d1/database/" + self.prod.database_id + "/query"]:
            url.path = path
            with self.assertRaises(FlightError):
                check_request(Record(method="GET", url=url))
        url.path = script + "/settings"
        url.host = "dash.cloudflare.com"
        with self.assertRaises(FlightError):
            check_request(Record(method="GET", url=url))

    def test_missing_worker_never_guesses_a_route(self):
        self.scripts.list.return_value.result = [Record(id=LIVE), Record(id="private-other-worker")]
        with self.assertRaises(FlightError) as caught:
            inspect(self.api, {})
        self.assertNotIn("private-other-worker", str(caught.exception))
        self.scripts.subdomain.get.assert_not_called()

    def test_status_reports_numeric_codes_only(self):
        response = Mock()
        response.json.return_value = {"errors": [{"code": 10001, "message": "private"}, {"code": "private"}]}
        message = status_message(Record(response=response, status_code=400))
        self.assertIn("10001", message)
        self.assertNotIn("private", message)
