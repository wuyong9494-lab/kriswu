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

    def test_extra_organizer_requires_primary_secret_and_protected_storage(self):
        extra = ("DUTY_HOURS_EXTRA_ORGANIZER", "secret_text")
        valid = replace(self.target, bindings=self.target.bindings | {extra})
        self.assertEqual(deploy.organizer_policy(valid), deploy.ENROLLED_POLICY)
        for invalid in (frozenset({extra}), self.target.bindings | {(extra[0], "plain_text")}):
            with self.assertRaises(FlightError):
                deploy.organizer_policy(replace(self.target, bindings=invalid), allow_new_selector=True)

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

    def run_update(self, active=None, current=None, previous=(9, {}, False), origin=None, module=None,
                   allow_new_selector=False):
        after = replace(self.target, version=self.new)
        def fetch(url):
            self.assertTrue(url.startswith(deploy.TEST_ORIGIN + "/v1/"))
            if url.endswith("/hours/ready"):
                return self.policy
            return self.health if url.endswith("/health") else self.config
        with patch.object(deploy, "isolated_target", side_effect=current or [self.target, after]), \
             patch.object(deploy, "active_version", side_effect=active or [self.new, self.old]):
            return deploy.update(self.reader, self.writer, {}, origin or self.target, previous,
                                 module or deploy.module_bytes(), fetch=fetch, sleep=lambda _: None,
                                 allow_new_selector=allow_new_selector)

    def gateway_admin(self, existing=False):
        self.bindings[1]["name"] = "ADMIN_SECRET"
        self.target = replace(self.target, bindings=frozenset((b["name"], b["type"]) for b in self.bindings))
        selector = {"type": "plain_text", "name": "DUTY_HOURS_AUTH_MODE", "text": "gateway-admin-v1"}
        self.bindings.append(selector)
        after = replace(self.target, version=self.new, bindings=self.target.bindings | {deploy.SELECTOR_BINDING})
        if existing:
            self.target = replace(self.target, bindings=after.bindings)
        self.policy = {"organizerPolicy": "gateway-admin-v1"}
        return [self.target, after]

    def test_selector_only_added_on_explicit_deployment_with_secret(self):
        current = self.gateway_admin()
        with self.assertRaises(FlightError):
            self.run_update()
        for wrong in (("DUTY_HOURS_ADMIN_IDS","plain_text"), ("DUTY_HOURS_AUTH_MODE","secret_text")):
            with self.assertRaises(FlightError):
                self.run_update(origin=replace(self.target, bindings=self.target.bindings | {wrong}),
                                allow_new_selector=True)
        with self.assertRaises(FlightError):
            self.run_update(origin=replace(self.target, bindings=frozenset({("ADMIN_SECRET", "plain_text")})),
                            allow_new_selector=True)
        self.writer.post.assert_not_called()
        with patch("wumind_testflight.check_anonymous_access") as probe:
            self.assertTrue(self.run_update(current=current, allow_new_selector=True))
            probe.assert_called_once_with()
        metadata = json.loads(self.writer.post.call_args.kwargs["files"]["metadata"][1])
        self.assertEqual(metadata["bindings"], [
            {"type":"inherit", "name":name} for name in ["ADMIN_SECRET", "DB", "TEST_SETTING"]
        ] + [self.bindings[-1]])

    def test_testing_issuer_only_for_fresh_enrolled_binding(self):
        self.bindings.append({"type": "secret_text", "name": deploy.SIGNER})
        expected = replace(self.target, version=self.new, bindings=self.target.bindings | {deploy.SIGNER_BINDING})
        def provision(target, src):
            return deploy.update(self.reader, self.writer, {}, target, (9, {}, False), deploy.module_bytes(),
                                 fetch=src, sleep=lambda _: None, provision=True)
        with self.assertRaises(FlightError):
            provision(replace(self.target, bindings=self.target.bindings | {(deploy.SIGNER, "plain_text")}), Mock())
        self.writer.post.assert_not_called()
        with patch.object(deploy, "isolated_target", side_effect=[self.target, expected]), \
             patch.object(deploy, "new_issuer", return_value=("dummy", "synthetic")):
            self.assertTrue(provision(self.target, Mock(side_effect=[self.health,self.config,self.policy,
                                                                  {"publicKey":"synthetic"}])))
        entries = json.loads(self.writer.post.call_args.kwargs["files"]["metadata"][1])["bindings"]
        self.assertEqual(entries[-1], {"type":"secret_text","name":deploy.SIGNER,"text":"dummy"})
        self.assertTrue(all(entry["type"] == "inherit" for entry in entries[:-1]))

    def test_existing_selector_is_inherited_and_roster_has_priority(self):
        current = self.gateway_admin(existing=True)
        with patch("wumind_testflight.check_anonymous_access") as probe:
            self.assertTrue(self.run_update(current=current, allow_new_selector=True))
            probe.assert_called_once_with()
        metadata = json.loads(self.writer.post.call_args.kwargs["files"]["metadata"][1])
        self.assertTrue(all(binding["type"] == "inherit" for binding in metadata["bindings"]))
        roster = self.target.bindings | {("DUTY_HOURS_ADMIN_IDS","secret_text")}
        self.assertEqual(deploy.organizer_policy(replace(self.target, bindings=roster), True), "enrolled-v1")
        self.assertFalse(self.run_update(origin=replace(self.target, bindings=roster), previous=(9, {}, True)))

    def test_settings_show_staged_selector_but_only_prior_revision_serves_traffic(self):
        prior, after = self.gateway_admin()
        mixed = replace(prior, bindings=after.bindings)
        with patch("wumind_testflight.check_anonymous_access"):
            self.assertTrue(self.run_update(current=[mixed, after], allow_new_selector=True))
        self.activate.assert_called_once()
        self.activate.reset_mock()
        for other in [replace(mixed, database=self.other), replace(mixed, version=self.other),
                      replace(mixed, bindings=mixed.bindings | {("OTHER", "plain_text")})]:
            with self.assertRaisesRegex(FlightError, "No traffic switched"):
                self.run_update(current=[other], allow_new_selector=True)
            self.activate.assert_not_called()

    def test_resume_single_verified_selector_revision_no_second_upload(self):
        prior, after = self.gateway_admin()
        mixed = replace(prior, bindings=after.bindings)
        history = [Record(id=self.new), Record(id=self.old)]
        self.versions.list.return_value.result.items = history
        new = self.reader.get.return_value["result"]
        new["annotations"] = {"workers/message": deploy.TAG}
        old = {"id":self.old,"number":9,"resources":{"bindings":self.bindings[:-1]}}
        self.reader.get.side_effect = lambda path, **kw: {"result":old if path.endswith(self.old) else new}
        staged = deploy.staged_selector(self.reader, mixed)
        self.assertEqual(staged[:3], (prior, (9,{},False), self.new))
        self.assertEqual(deploy.staged_selector(self.reader, prior), staged)
        with patch.dict(new["annotations"], {"workers/message":"another"}), self.assertRaises(FlightError):
            deploy.staged_selector(self.reader, mixed)
        history.insert(1, Record(id=self.other))
        with self.assertRaises(FlightError):
            deploy.staged_selector(self.reader, mixed)
        del history[1]
        with patch.object(deploy, "isolated_target", side_effect=[mixed,mixed,mixed,after]), \
             patch.object(deploy, "verify_organizer_policy"):
            args = (self.reader,self.writer,{},prior,staged[1],deploy.module_bytes())
            with self.assertRaises(FlightError):
                deploy.update(*args, allow_new_selector=True, reviewed_stage="unrelated")
            self.activate.assert_not_called()
            self.assertTrue(deploy.update(*args, fetch=lambda url:self.health if url.endswith("health") else self.config,
                              sleep=lambda _:None, allow_new_selector=True, reviewed_stage=staged[3]))
        self.writer.post.assert_not_called()
        self.activate.assert_called_once()

    def test_staged_selector_must_be_exact(self):
        current = self.gateway_admin()
        for change in ({"text": "unknown"}, {"type": "secret_text"}, {"name": "OTHER"}):
            with patch.dict(self.bindings[-1], change), self.assertRaises(FlightError):
                self.run_update(current=current, allow_new_selector=True)
        self.bindings.pop()
        with self.assertRaises(FlightError):
            self.run_update(current=current, allow_new_selector=True)
        self.activate.assert_not_called()

    def test_unexpected_selector_or_anonymous_grant_rolls_back(self):
        current = self.gateway_admin()
        for mode in ("enrolled-v1", "gateway-admin-v1"):
            self.policy = {"organizerPolicy": mode}
            self.activate.reset_mock()
            with patch("wumind_testflight.check_anonymous_access", side_effect=FlightError("grant")) as probe, \
                 self.assertRaisesRegex(FlightError, "restored"):
                self.run_update(current=current, allow_new_selector=True)
            self.assertEqual(probe.call_count, 3 if mode == "gateway-admin-v1" else 0)
            self.assertEqual([c.kwargs["versions"][0]["version_id"] for c in self.activate.call_args_list],
                             [self.new, self.old])

    def test_missing_selector_after_switch_rolls_back(self):
        self.gateway_admin()
        with self.assertRaisesRegex(FlightError, "restored"):
            self.run_update(allow_new_selector=True)
        self.assertEqual(self.activate.call_count, 2)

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
