import copy
import importlib.util
from pathlib import Path
import unittest


SCRIPT = Path(__file__).resolve().parents[1] / ".github/scripts/native-campaign-approval.py"
SPEC = importlib.util.spec_from_file_location("native_campaign_approval", SCRIPT)
POLICY = importlib.util.module_from_spec(SPEC)
SPEC.loader.exec_module(POLICY)


class CampaignApprovalTests(unittest.TestCase):
    def setUp(self):
        request = dict.fromkeys(POLICY.LIVE_FIELDS, "reviewed")
        request.update(phase="prepare", execution_contract="physical-v1", nonce="a" * 64,
                       experiment_started_at=100, deadline_at=5500, candidate={"sha": "a" * 40},
                       integration={"live_merge_sha": "b" * 40, "merge_sha": "c" * 40,
                                    "live_merge_tree": "d" * 40, "merge_tree": "d" * 40,
                                    "integration_review_approval_sha256": "a" * 64,
                                    "signed_object_comparison_sha256": "b" * 64},
                       workspace="preparation", shadow_workspace="execution")
        exact = {key: ["Suite/testOne", "Suite/testTwo"] for key in POLICY.ROSTERS}
        proofs = dict.fromkeys(POLICY.PROOF_FIELDS, "d" * 64)
        self.campaign = {
            "schema": 1, "scope": "full-physical", "prepare_request": request,
            "native": {"nonce": "b" * 64, "evidence": "native-return", "rosters": "native-rosters"},
            "proofs": proofs, "minimum_remaining_seconds": {"prepare": 2700, "native": 1900},
            "consumed_nonces": ["c" * 64], "unavailable_nonces": ["e" * 64],
            "expected_named_rosters": exact,
        }
        self.pin = POLICY.sha256(self.campaign)
        self.live = {
            "request": {key: copy.deepcopy(request[key]) for key in POLICY.LIVE_FIELDS},
            "proofs": copy.deepcopy(proofs), "ordinary_ci": "PASS", "rowstack1": "PASS",
            "active_lease": False, "owned_processes_quiescent": True, "consumed_nonces": ["c" * 64],
        }
        self.native_live = {**self.live, "consumed_nonces": ["c" * 64, "a" * 64],
                            "preparation_manifest_sha256": "f" * 64}
        rosters = {key: list(exact[key]) for key in exact if not key.endswith("_debug")}
        rosters["candidate"] = request["candidate"]
        worker = {"nonce": request["nonce"], "request_sha256": POLICY.sha256(request), "completed_at": 850,
                  "outcome": "executed-awaiting-independent-verification", "transport": "known",
                  "owned_alive": False, "qualification": False}
        self.preparation = {
            "first_return": {"first_intact_return_pinned": True, "expected_nonce": request["nonce"],
                             "request_sha256": worker["request_sha256"], "worker_result": worker,
                             "manifest_sha256": "f" * 64},
            "review": {"status": "PASS", "test_methods_executed": False,
                       "source_maps_before_after_exact": True, "four_actual_images_and_discovery_bindings": "PASS",
                       "roster_sha256": POLICY.sha256(rosters)},
            "rosters": rosters, "discovered_named_rosters": copy.deepcopy(exact),
        }

    def prepare(self, *, now=101, pin=None):
        return POLICY.authorize(self.campaign, pin or self.pin, self.live, "prepare", now=now)

    def native(self, *, now=900):
        return POLICY.authorize(self.campaign, self.pin, self.native_live, "native", now=now,
                                preparation=self.preparation)

    def test_one_pin_binds_both_phases_without_certifying_execution(self):
        request, phase_pin = self.prepare()
        self.assertEqual(request, self.campaign["prepare_request"])
        self.assertEqual(phase_pin, POLICY.sha256(request))
        self.preparation["discovered_named_rosters"]["app_debug"].reverse()
        request, phase_pin = self.native()
        self.assertEqual(phase_pin, POLICY.sha256(request))
        self.assertEqual(request["phase"], "native")
        self.assertEqual(request["nonce"], self.campaign["native"]["nonce"])
        self.assertEqual(request["workspace"], "execution")
        self.assertEqual(request["roster_sha256"], self.preparation["review"]["roster_sha256"])
        self.assertEqual(request["deadline_at"], 5500)
        self.assertNotIn("qualification", request)

    def test_live_source_ci_tool_and_authority_must_match(self):
        for field in ("candidate", "integration", "tools", "profile", "ordinary_ci_attempt"):
            with self.subTest(field=field):
                original = self.live["request"][field]
                self.live["request"][field] = "changed"
                with self.assertRaisesRegex(ValueError, "changed source"):
                    self.prepare()
                self.live["request"][field] = original
        for field in ("ordinary_ci", "rowstack1"):
            with self.subTest(field=field):
                self.live[field] = "cancelled"
                with self.assertRaisesRegex(ValueError, "changed source"):
                    self.prepare()
                self.live[field] = "PASS"
        integration = self.campaign["prepare_request"]["integration"]
        integration.pop("integration_review_approval_sha256")
        self.live["request"]["integration"] = copy.deepcopy(integration)
        with self.assertRaisesRegex(ValueError, "equivalence review"):
            self.prepare(pin=POLICY.sha256(self.campaign))
        integration["integration_review_approval_sha256"] = "a" * 64
        self.live["request"]["integration"] = copy.deepcopy(integration)
        self.live["proofs"]["authority"] = "unapproved execution owner"
        with self.assertRaisesRegex(ValueError, "physical proof"):
            self.prepare()

    def test_insufficient_runway_changed_deadline_and_nonce_reuse_stop(self):
        for now in (99, 2801, 5500):
            with self.subTest(now=now), self.assertRaisesRegex(ValueError, "runway"):
                self.prepare(now=now)
        with self.assertRaisesRegex(ValueError, "runway"):
            self.native(now=3601)
        self.campaign["prepare_request"]["deadline_at"] += 1
        with self.assertRaisesRegex(ValueError, "exact approval"):
            self.prepare()
        with self.assertRaisesRegex(ValueError, "runway"):
            self.prepare(pin=POLICY.sha256(self.campaign))
        self.campaign["prepare_request"]["deadline_at"] -= 1
        for nonce in ("a" * 64, "c" * 64, "e" * 64):
            with self.subTest(nonce=nonce), self.assertRaisesRegex(ValueError, "nonce"):
                self.campaign["native"]["nonce"] = nonce
                self.prepare(pin=POLICY.sha256(self.campaign))

    def test_consumed_nonce_and_unknown_ownership_prevent_reentry(self):
        self.live["consumed_nonces"].append("a" * 64)
        with self.assertRaisesRegex(ValueError, "ledger or process custody"):
            self.prepare()
        self.live["consumed_nonces"].pop()
        self.native_live["owned_processes_quiescent"] = False
        with self.assertRaisesRegex(ValueError, "ledger or process custody"):
            self.native()
        self.native_live["owned_processes_quiescent"] = True
        self.native_live["consumed_nonces"].append("b" * 64)
        with self.assertRaisesRegex(ValueError, "ledger or process custody"):
            self.native()

    def test_roster_drift_and_missing_or_red_proof_cannot_issue_native_pin(self):
        preparation = copy.deepcopy(self.preparation)
        for path, replacement in (
            (("discovered_named_rosters", "app_debug"), ["Suite/testOne", "Suite/testOther"]),
            (("discovered_named_rosters", "package_asan"), ["Suite/testTwo", "Suite/testOne"]),
            (("first_return", "manifest_sha256"), "0" * 64),
            (("first_return", "worker_result", "outcome"), "failed"),
            (("first_return", "worker_result", "qualification"), True),
            (("review", "status"), "PARTIAL"),
            (("review", "test_methods_executed"), True),
        ):
            with self.subTest(path=path), self.assertRaises(ValueError):
                self.preparation = copy.deepcopy(preparation)
                member = self.preparation
                for field in path[:-1]:
                    member = member[field]
                member[path[-1]] = replacement
                self.native()
        self.preparation = None
        with self.assertRaisesRegex(ValueError, "missing independent discovery"):
            self.native()


if __name__ == "__main__":
    unittest.main()
