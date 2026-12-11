#!/usr/bin/env python3
"""Bind approved campaign phases for the independently pinned physical controller."""

import argparse
import hashlib
import json
import math
from pathlib import Path
import re
import time


CEILING = 5400
LIVE_FIELDS = (
    "repository", "candidate", "integration", "ordinary_ci_run", "ordinary_ci_attempt",
    "tools", "profile", "approved_xctest_aliases", "approved_xctest_alias_proof_sha256",
    "swiftpm_build_system", "execution_contract", "ledger_root", "ledger_id",
)
PROOF_FIELDS = {
    "classification_sha256", "hosted_sha256", "checkpoint_sha256",
    "controller_pins_sha256", "roster_delta_sha256", "authority",
}
ROSTERS = {"app_debug", "package_debug", "app_asan", "package_asan", "app_release", "package_release"}


def require(condition, reason):
    """Refuse to issue a phase pin if any binding is missing or changed."""
    if not condition:
        raise ValueError(reason)


def sha256(data):
    """Use the existing physical controller's canonical JSON request digest."""
    canonical = json.dumps(data, sort_keys=True, separators=(",", ":"), allow_nan=False) + "\n"
    return hashlib.sha256(canonical.encode()).hexdigest()


def is_digest(value):
    """Recognize a SHA-256 digest or 32-byte nonce."""
    return isinstance(value, str) and re.fullmatch(r"[a-f0-9]{64}", value) is not None


def nonce_set(values):
    """Require an exact set of valid nonce records."""
    require(type(values) is list and all(map(is_digest, values)), "invalid ledger nonce")
    require(len(set(values)) == len(values), "duplicate ledger nonce")
    return set(values)


def same_roster(group, expected, observed):
    """Preserve fixed ASan order and exact discovered membership."""
    return type(observed) is list and len(expected) == len(observed) and (
        expected == observed if group.endswith("_asan") else set(expected) == set(observed)
    )


def authorize(campaign, approval_sha256, live, phase, *, now, preparation=None):
    """Return an existing worker request and pin after read-only controller checks."""
    require(type(campaign["schema"]) is int and campaign["schema"] == 1
            and campaign["scope"] == "full-physical"
            and sha256(campaign) == approval_sha256, "campaign lacks exact approval")
    request = campaign["prepare_request"]
    native = campaign["native"]
    require(phase in ("prepare", "native") and request["phase"] == "prepare"
            and set(native) == {"nonce", "evidence", "rosters"}, "unknown execution phase")
    integration = request["integration"]
    if integration["merge_sha"] != integration["live_merge_sha"]:
        require(integration["merge_tree"] == integration["live_merge_tree"]
                and is_digest(integration.get("integration_review_approval_sha256"))
                and is_digest(integration.get("signed_object_comparison_sha256")),
                "different integration identities require exact equivalence review")
    approved_live = {field: request[field] for field in LIVE_FIELDS}
    proofs = campaign["proofs"]
    require(sha256(live["request"]) == sha256(approved_live)
            and set(proofs) == PROOF_FIELDS and live["proofs"] == proofs
            and isinstance(proofs["authority"], str) and bool(proofs["authority"].strip())
            and all(is_digest(proofs[key]) for key in PROOF_FIELDS - {"authority"})
            and live["ordinary_ci"] == live["rowstack1"] == "PASS",
            "invalid or changed source, CI, tool, scope or physical proof")

    start, end = request["experiment_started_at"], request["deadline_at"]
    runway = campaign["minimum_remaining_seconds"]
    require(all(type(value) in (float, int) and math.isfinite(value) for value in (start, end, now))
            and end - start == CEILING
            and all(type(runway[key]) is int for key in ("prepare", "native"))
            and 0 < runway["native"] < runway["prepare"] <= CEILING
            and start <= now <= end - runway[phase], "expired or insufficient campaign runway")

    consumed = nonce_set(campaign["consumed_nonces"])
    reserved = nonce_set(campaign["unavailable_nonces"])
    prep_nonce = request["nonce"]
    new = nonce_set([prep_nonce, native["nonce"]])
    require(not new & (consumed | reserved), "phase nonce already used or held")
    needed = consumed | ({prep_nonce} if phase == "native" else set())
    require(live["active_lease"] is False and live["owned_processes_quiescent"] is True
            and nonce_set(live["consumed_nonces"]) == needed, "ledger or process custody changed")

    expected = campaign["expected_named_rosters"]
    require(set(expected) == ROSTERS and all(
        type(group) is list and group
        and all(isinstance(name, str) and re.fullmatch(r"\w+/test\w+", name) for name in group)
        and len(set(group)) == len(group) for group in expected.values()
    ), "missing or invalid reviewed roster")
    if phase == "prepare":
        require(preparation is None, "preparation already provided")
        return request, sha256(request)

    require(preparation is not None, "missing independent discovery proof")
    first = preparation["first_return"]
    worker = first["worker_result"]
    review = preparation["review"]
    roster = preparation["rosters"]
    observed = preparation["discovered_named_rosters"]
    prep_pin = sha256(request)
    roster_pin = sha256(roster)
    require(first["first_intact_return_pinned"] is True
            and is_digest(first["manifest_sha256"])
            and first["manifest_sha256"] == live["preparation_manifest_sha256"]
            and first["expected_nonce"] == worker["nonce"] == prep_nonce
            and first["request_sha256"] == worker["request_sha256"] == prep_pin
            and worker["outcome"] == "executed-awaiting-independent-verification"
            and worker["transport"] == "known" and worker["owned_alive"] is False
            and worker["qualification"] is False and start <= worker["completed_at"] <= end,
            "missing or unclean first preparation return")
    require(review["status"] == "PASS" and review["test_methods_executed"] is False
            and review["source_maps_before_after_exact"] is True
            and review["four_actual_images_and_discovery_bindings"] == "PASS"
            and review["roster_sha256"] == roster_pin
            and roster["candidate"] == request["candidate"] and set(observed) == ROSTERS
            and all(same_roster(key, expected[key], observed[key]) for key in ROSTERS)
            and all(same_roster(key, expected[key], roster[key]) for key in ROSTERS
                    if not key.endswith("_debug")), "discovery changed names, source or execution proof")
    native_request = dict(request, **native, phase="native", workspace=request["shadow_workspace"],
                          roster_sha256=roster_pin)
    return native_request, sha256(native_request)


def unique_object(pairs):
    """Reject duplicate keys in an approval or proof file."""
    result = dict(pairs)
    require(len(result) == len(pairs), "duplicate JSON key")
    return result


def main():
    """Emit only a worker request and pin for the requested phase."""
    parser = argparse.ArgumentParser(description=__doc__)
    parser.add_argument("phase", choices=("prepare", "native"))
    parser.add_argument("campaign", type=Path)
    parser.add_argument("approval_sha256")
    parser.add_argument("live", type=Path)
    parser.add_argument("--preparation", type=Path)
    args = parser.parse_args()

    def read(path):
        return json.loads(path.read_bytes(), object_pairs_hook=unique_object)

    try:
        request, approval = authorize(read(args.campaign), args.approval_sha256, read(args.live), args.phase,
                                      now=time.time(), preparation=read(args.preparation) if args.preparation else None)
    except (KeyError, TypeError, OSError):
        parser.error("missing or malformed campaign inputs")
    except ValueError as error:
        parser.error(str(error))
    print(json.dumps({"request": request, "request_sha256": approval}, sort_keys=True, allow_nan=False))


if __name__ == "__main__":
    main()
