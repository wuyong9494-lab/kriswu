"""Test Worker-only planning, version staging, isolation and rollback with no network."""
from dataclasses import replace
import json
from types import SimpleNamespace as Record
import unittest
from unittest.mock import Mock, patch
from uuid import UUID

import wumind_cloudflare_deploy as deploy
from wumind_cloudflare_check import TEST, LIVE, Target, FlightError


class DeploymentTests(unittest.TestCase):
    def setUp(self):
        self.account = "a" * 32
        self.db, self.old, self.new, self.other = [str(UUID(int=x)) for x in (1, 2, 3, 4)]
        self.target = Target(deploy.TEST_ORIGIN, self.account, self.db, self.old,
                             frozenset({("DB", "d1"), ("DUTY_HOURS_ADMIN_IDS", "secret_text"), ("TEST_SETTING", "plain_text")}))
        self.reader, self.writer = Mock(), Mock()
        self.versions = self.reader.workers.scripts.versions
        self.versions.list.return_value.result.items = [Record(id=self.new)]
        self.writer.post.return_value = {"result": {"id": self.new}}
        self.bindings = [{"type": "d1", "name": "DB", "id": self.db},
                         {"type": "secret_text", "name": "DUTY_HOURS_ADMIN_IDS"},
                         {"type": "plain_text", "name": "TEST_SETTING"}]
        self.reader.get.return_value = {"result": {"id": self.new, "number": 10,
                                                  "resources": {"bindings": self.bindings}}}
        self.activate = self.writer.workers.scripts.deployments.create
        self.health = {"service": "wumind-billing-gateway", "ok": True,
                       "projectBudgetVersion": 1, "appleProductionIAPEnabled": False}
        self.config = {"appleIAPProductionEnabled": False, "searchConfigured": True}
        self.policy = {"organizerPolicy": "enrolled-v1"}

    def test_only_two_pinned_write_urls(self):
        path = deploy.API + deploy.script_path(self.account)
        for tail in ("/versions?bindings_inherit=strict", "/deployments"):
            deploy.write_guard(Record(method="POST", url=path + tail), self.account)
            for other in (path.replace(TEST, LIVE), path.replace(self.account, "b"*32),
                          path.replace("api.cloudflare.com", "api.cloudflare.com.example"),
                          path.replace("https:", "http:")):
                with self.assertRaises(FlightError):
                    deploy.write_guard(Record(method="POST", url=other + tail), self.account)
        for method, tail in (("PUT", "/deployments"), ("POST", "/versions"),
                             ("POST", "/secrets"), ("POST", "/deployments?force=true")):
            with self.assertRaises(FlightError):
                deploy.write_guard(Record(method=method, url=path + tail), self.account)

    def test_draft_or_incorrect_d1_and_changed_bindings_block_activation(self):
        with self.assertRaises(FlightError):
            deploy.version_info(self.reader, self.target, self.old)
        for attr, value in (("id", self.other), ("type", "service"), ("name", "another")):
            with patch.dict(self.bindings[0], {attr: value}), self.assertRaises(FlightError):
                deploy.version_info(self.reader, self.target, self.new)
        self.activate.assert_not_called()

    def run_update(self, active=None, current=None, previous=(9, {}, False), origin=None, module=None):
        after = replace(self.target, version=self.new)
        def fetch(url):
            self.assertTrue(url.startswith(deploy.TEST_ORIGIN + "/v1/"))
            if url.endswith("/hours/ready"):
                return self.policy
            return self.health if url.endswith("/health") else self.config
        with patch.object(deploy, "isolated_target", side_effect=current or [self.target, after]), \
             patch.object(deploy, "active_version", side_effect=active or [self.new, self.old]):
            return deploy.update(self.reader, self.writer, {}, origin or self.target, previous,
                                 module or deploy.module_bytes(), fetch=fetch, sleep=lambda _: None)

    def test_no_writes_for_already_reviewed_invalid_bundle_or_origin(self):
        self.assertTrue(self.run_update(previous=(9, {}, True)))
        with self.assertRaises(FlightError):
            self.run_update(module=b"not reviewed")
        with self.assertRaises(FlightError):
            self.run_update(origin=replace(self.target, origin="https://unrelated.example"))
        self.assertEqual(self.writer.mock_calls, [])

    def test_no_deploy_until_organizers_enrolled(self):
        for other in [set(), {("DUTY_HOURS_ADMIN_IDS", "plain_text")}]:
            bindings = frozenset({("DB", "d1")} | other)
            with self.assertRaisesRegex(FlightError, "organizers"):
                self.run_update(origin=replace(self.target, bindings=bindings))
            self.writer.post.assert_not_called()

    def test_stages_only_inherited_bindings_and_one_deployment(self):
        self.assertTrue(self.run_update())
        args = self.writer.post.call_args
        self.assertEqual(args.args[0], deploy.script_path(self.account) + "/versions")
        self.assertEqual(args.kwargs["options"]["params"], {"bindings_inherit": "strict"})
        metadata = json.loads(args.kwargs["files"]["metadata"][1])
        self.assertEqual(metadata["bindings"], [{"type": "inherit", "name": "DB"},
                                               {"type": "inherit", "name": "DUTY_HOURS_ADMIN_IDS"},
                                               {"type": "inherit", "name": "TEST_SETTING"}])
        self.activate.assert_called_once_with(TEST, account_id=self.account, strategy="percentage",
                                              versions=[{"version_id": self.new, "percentage": 100}])

    def test_race_before_switch_and_unexpected_revision_never_activate(self):
        with self.assertRaises(FlightError):
            self.run_update(current=[replace(self.target, version=self.other)])
        with self.assertRaises(FlightError):
            self.run_update(previous=(8, {}, False))
        self.activate.assert_not_called()

    def test_missing_search_never_passes_or_fabricates_configuration(self):
        self.config["searchConfigured"] = False
        self.assertFalse(self.run_update())
        self.assertFalse(self.config["searchConfigured"])
        self.assertEqual(self.activate.call_count, 1)

    def test_unavailable_organizer_policy_rolls_back(self):
        self.policy = {"organizerPolicy": "unavailable"}
        with self.assertRaisesRegex(FlightError, "restored"):
            self.run_update()
        self.assertEqual([args.kwargs["versions"][0]["version_id"] for args in self.activate.call_args_list],
                         [self.new, self.old])

    def test_unhealthy_rolls_back_only_if_our_version_is_still_active(self):
        self.health["projectBudgetVersion"] = None
        with self.assertRaisesRegex(FlightError, "restored"):
            self.run_update()
        self.assertEqual([args.kwargs["versions"][0]["version_id"] for args in self.activate.call_args_list],
                         [self.new, self.old])
        self.activate.reset_mock()
        with self.assertRaisesRegex(FlightError, "externally"):
            self.run_update(active=[self.other])
        self.assertEqual(self.activate.call_count, 1)

    def test_ambiguous_deployment_does_not_repeat_the_post(self):
        self.activate.side_effect = TimeoutError()
        with self.assertRaisesRegex(FlightError, "receipt uncertain"):
            self.run_update(active=[self.old])
        self.assertEqual(self.activate.call_count, 1)
