import contextlib
import copy
import hashlib
import importlib.util
import io
import json
import os
from pathlib import Path
import re
import subprocess
import tempfile
import textwrap
import unittest
from unittest import mock

ROOT = Path(__file__).resolve().parents[1]
SPEC = importlib.util.spec_from_file_location("native_workload_policy", ROOT / ".github/scripts/native-workload-policy.py")
POLICY = importlib.util.module_from_spec(SPEC)
SPEC.loader.exec_module(POLICY)
MANIFEST = json.loads((ROOT / ".github/qualification-selectors.json").read_text())
HEAD, BASE, WORKFLOW = "a" * 40, "b" * 40, "c" * 40
REPO = "owner/tracker"
APP = "app/VoodooTrackerX/VoodooTrackerX/"


def event():
    return {"number": 7, "pull_request": {"base": {"sha": BASE}, "head": {"sha": HEAD}}}


class ClassificationTests(unittest.TestCase):
    def setUp(self):
        temporary = tempfile.TemporaryDirectory(prefix="vtx-policy-git-", dir="/private/tmp")
        self.addCleanup(temporary.cleanup)
        self.work = Path(temporary.name)
        self.git("init", "-q", "-b", "main")
        self.write("README.md", "# Tracker\n")
        self.write("docs/native-qualification.md", "# Gate\n")
        self.write("docs/old.md", "# Old\n")
        self.write("core/frozen.c", "old\n")
        for name in ("TrackerTheme", "BlankTrackerDocument", "AppDelegate", "PlaybackEngine"):
            self.write(APP + name + ".swift", "old\n")
        self.test_path = POLICY.APP_TESTS + "AppDocumentEditTests.swift"
        self.write(self.test_path, "final class AppDocumentEditTests: XCTestCase {\n}\n")
        self.base = self.commit("base")
        for patch in (mock.patch.object(POLICY, "git", side_effect=self.git),
                      mock.patch.dict(os.environ, GITHUB_REPOSITORY=REPO)):
            patch.start()
            self.addCleanup(patch.stop)

    def git(self, *args):
        return subprocess.check_output(["git", "-c", "user.name=Fixture", "-c", "user.email=fixture@example.invalid", *args],
                                       cwd=self.work, stderr=subprocess.DEVNULL)

    def write(self, path, content):
        item = self.work / path
        item.parent.mkdir(parents=True, exist_ok=True)
        item.write_text(content)

    def commit(self, message):
        self.git("add", ".")
        self.git("commit", "-qm", message)
        return self.git("rev-parse", "HEAD").decode().strip()

    def prepare(self):
        self.head = self.commit("change")
        self.tree = self.git("rev-parse", "HEAD^{tree}").decode().strip()
        self.merge = self.git("commit-tree", self.tree, "-p", self.base, "-p", self.head, "-m", "integration").decode().strip()
        self.pr = {"number": 7, "state": "open", "merge_commit_sha": self.merge,
                   "base": {"sha": self.base, "repo": {"full_name": REPO}},
                   "head": {"sha": self.head, "repo": {"full_name": REPO}}, "body": None}
        self.event = {"number": 7, "pull_request": self.pr}
        self.rows = []
        for kind, old, new, *_ in POLICY.changes(self.base, self.head):
            row = {"filename": new or old, "status": {"A": "added", "M": "modified", "D": "removed", "R": "renamed"}.get(kind, "modified")}
            if kind == "R":
                row["previous_filename"] = old
            self.rows.append(row)
        self.pr["changed_files"] = len(self.rows)
        self.comments = []

    def fetch(self, route):
        if route == "pulls/7":
            return copy.deepcopy(self.pr)
        if route.startswith("pulls/7/files?per_page=100&page="):
            start = (int(route.rsplit("=", 1)[1]) - 1) * 100
            return self.rows[start:start + 100]
        if route.startswith("issues/7/comments"):
            return self.comments
        if route == f"commits/{self.merge}/pulls?per_page=100":
            return [self.pr]
        raise AssertionError(route)

    def scope(self, *, fetch=None, incumbent=False):
        return POLICY.scope("pull_request", self.event, self.merge, MANIFEST, incumbent, "policy", fetch or self.fetch)

    def declaration(self, groups, path, cases=(), **override):
        review = dict(base=self.base, head=self.head, tree=self.tree, groups=groups,
                      symbols={path: ["action"]}, cases=list(cases), reachability="Exact reviewed consumer.")
        review.update(override)
        self.pr["body"] = f"<!-- vtx-qualification\n{json.dumps(review)}\n-->"

    def add_leaf_case(self):
        self.write(self.test_path, "final class AppDocumentEditTests: XCTestCase {\n    func testNewAction() {}\n}\n")

    def test_verified_docs_renames_deletes_and_incumbent_bootstrap(self):
        (self.work / "docs/old.md").rename(self.work / "docs/new.md")
        self.write("README.md", "# Updated\n")
        self.prepare()
        self.assertEqual(self.scope()["risk"], "A")
        self.assertEqual(self.scope(incumbent=True)["risk"], "E")
        self.assertEqual(self.scope()["pr"], 7)

    def test_authoritative_status_requires_exact_maintainer_review(self):
        self.write("docs/native-qualification.md", "# Gate\n\nRecords the shipped status.\n")
        self.write("README.md", "# Updated status\n")
        self.prepare()
        plan = self.scope()
        self.assertEqual(plan["risk"], "E")
        body = "VTX-STATUS-ONLY " + " ".join(plan[key] for key in ("base", "head", "tree", "diff"))
        self.comments = [{"body": body, "user": {"login": "unrelated"}, "author_association": "OWNER"}]
        self.assertEqual(self.scope()["risk"], "E")
        self.comments[0]["user"]["login"] = "owner"
        self.assertEqual(self.scope()["risk"], "A")

    def test_cross_boundary_rename_and_policy_markdown_are_full(self):
        (self.work / "core/frozen.c").rename(self.work / "docs/frozen.md")
        (self.work / "docs/old.md").unlink()
        self.write(".github/instructions.md", "candidate policy\n")
        self.prepare()
        self.assertEqual(self.scope()["risk"], "E")

    def test_document_symlink_and_executable_mode_are_full(self):
        (self.work / "docs/aliased.md").symlink_to("../README.md")
        (self.work / "docs/old.md").chmod(0o755)
        self.prepare()
        self.assertEqual(self.scope()["risk"], "E")

    def test_partial_duplicate_raced_and_mismatched_scope(self):
        for index in range(101):
            self.write(f"docs/page-{index}.md", f"# Page {index}\n")
        self.prepare()
        self.assertEqual(self.scope()["risk"], "A")
        for last in ([], self.rows[:1], [{"filename": "docs/unrelated.md", "status": "added"}]):
            def fetch(route):
                return last if route.endswith("page=2") else self.fetch(route)
            self.assertEqual(self.scope(fetch=fetch)["risk"], "E")
        first = copy.deepcopy(self.pr)
        self.pr["body"] = "changed while reading"
        fetch = mock.Mock(side_effect=[first, self.rows[:100], self.rows[100:], self.pr])
        self.assertEqual(self.scope(fetch=fetch)["risk"], "E")
        self.pr["changed_files"] = 3001
        self.assertEqual(self.scope()["risk"], "E")

    def test_presentation_and_stale_declaration(self):
        path = APP + "TrackerTheme.swift"
        self.write(path, "updated\n")
        self.prepare()
        self.declaration(["tracker-presentation"], path)
        result = self.scope()
        self.assertEqual(result["risk"], "B")
        self.assertEqual(len(result["app"]), 44)
        self.declaration(["tracker-presentation"], path, tree=HEAD)
        self.assertEqual(self.scope()["risk"], "E")

    def test_document_edit_requires_a_real_named_case(self):
        path = APP + "BlankTrackerDocument.swift"
        self.write(path, "updated\n")
        self.add_leaf_case()
        self.prepare()
        self.declaration(["document-history"], path)
        self.assertEqual(self.scope()["risk"], "E")
        self.declaration(["document-history"], path, ["AppDocumentEditTests/testNewAction"])
        self.assertEqual(self.scope()["risk"], "C")

    def test_direct_fields_and_keymap_retain_d_coverage(self):
        path = APP + "AppDelegate.swift"
        self.write(path, "updated\n")
        self.add_leaf_case()
        self.prepare()
        cases = ["AppDocumentEditTests/testNewAction"]
        self.declaration(["tracker-presentation"], path, cases)
        self.assertEqual(self.scope()["risk"], "E")
        self.declaration(["tracker-fields", "graphical-keymap"], path, cases)
        result = self.scope()
        self.assertEqual(result["risk"], "D")
        self.assertTrue(result["asan"])
        self.assertTrue(result["package"])
        self.assertIn(cases[0], result["app"])
        self.assertIn("AppDocumentEditTests/testTrackerAndSongOrderActionsShareOneChronologicalHistory", result["app"])

    def test_planner_cannot_take_focused_scope(self):
        path = APP + "PlaybackEngine.swift"
        self.write(path, "updated\n")
        self.add_leaf_case()
        self.prepare()
        self.declaration(["tracker-fields"], path, ["AppDocumentEditTests/testNewAction"])
        self.assertEqual(self.scope()["risk"], "E")

    def test_main_docs_merge_and_unadmitted_push(self):
        self.write("README.md", "# Updated\n")
        self.prepare()
        self.pr.update(state="closed", merged=True, merged_by={"login": "owner"})
        event = {"before": self.base, "forced": False}
        def evaluate():
            return POLICY.scope("push", event, self.merge, MANIFEST, False, "policy", self.fetch)
        self.assertEqual(evaluate()["risk"], "A")
        self.pr["merged_by"]["login"] = "someone-else"
        self.assertEqual(evaluate()["risk"], "E")
        self.pr["merged_by"]["login"] = "owner"
        event["forced"] = True
        self.assertEqual(evaluate()["risk"], "E")
        self.assertEqual(POLICY.scope("push", {"before": self.base, "forced": False}, self.head,
                                      MANIFEST, False, "policy", lambda _: [])["risk"], "E")


class ReceiptTests(unittest.TestCase):
    def test_source_for_schedule_and_exact_dispatch(self):
        self.assertEqual(POLICY.source_for("schedule", {}, "refs/heads/main", WORKFLOW, WORKFLOW), WORKFLOW)
        self.assertEqual(POLICY.source_for("workflow_dispatch", {"inputs": {"candidate_sha": HEAD}},
                                          "refs/heads/main", WORKFLOW, HEAD), HEAD)
        for ref, requested in [("refs/heads/topic", HEAD), ("refs/heads/main", "main"), ("refs/heads/main", BASE)]:
            with self.assertRaises(ValueError):
                POLICY.source_for("workflow_dispatch", {"inputs": {"candidate_sha": HEAD}}, ref, WORKFLOW, requested)

    def test_credit_requires_exact_identity_and_executed_jobs(self):
        plan = dict(event="push", tree=WORKFLOW, source=HEAD, base=BASE, head=HEAD, pr=7,
                    merge_base=BASE, diff="diff", policy="policy", risk="E", groups=[], app=[],
                    asan=[], package=[], incumbent=False)
        names = ["scope", "macos-checks", "qualification", "ROWSTACK1 arm64 ASan default worker"]
        jobs = [dict(name=name, id=i, conclusion="success", runner_id=i, steps=[{}])
                for i, name in enumerate(names, 1)]
        receipt = dict(run=9, attempt=2, passed=True, plan={**plan, "event": "pull_request", "incumbent": True},
                       mac={"tree": WORKFLOW, "profile": {"image": "actual"}, "incumbent_baseline": True},
                       rowstack={"tree": WORKFLOW, "profile": {"image": "actual"}})

        def fetch(route):
            if route.startswith("actions/workflows/"):
                return dict(workflow_runs=[dict(event="pull_request", head_sha=HEAD, conclusion="success", id=9, run_attempt=2)])
            if "/artifacts?" in route:
                return dict(artifacts=[dict(name="vtx-qualification-9-2", id=1, expired=False)])
            if route == f"git/commits/{HEAD}":
                return {"sha": HEAD, "tree": {"sha": WORKFLOW}, "parents": [{"sha": BASE}, {"sha": HEAD}]}
            return dict(jobs=jobs, total_count=len(jobs))

        self.assertEqual(POLICY.credit_for(plan, fetch, lambda _: receipt)["attempt"], 2)
        for key, value in [("tree", BASE), ("policy", "changed-profile"), ("diff", "other")]:
            altered = {**receipt, "plan": {**receipt["plan"], key: value}}
            self.assertIsNone(POLICY.credit_for(plan, fetch, lambda _: altered))
        for outcome in ("skipped", "cancelled", "failure"):
            jobs[1]["conclusion"] = outcome
            self.assertIsNone(POLICY.credit_for(plan, fetch, lambda _: receipt))


class WorkflowSourceTests(unittest.TestCase):
    def workflow(self):
        return (ROOT / ".github/workflows/issue516-loop-native.yml").read_text()

    def expression(self, expression, kind, candidate=HEAD, run="101"):
        values = {"github.event_name": kind, "inputs.candidate_sha": candidate,
                  "github.sha": WORKFLOW, "github.workflow": "issue516-loop-native", "github.run_id": run}
        def evaluate(match):
            text = match[1].strip()
            for key, value in values.items():
                text = text.replace(key, repr(value))
            return eval(text.replace("&&", " and ").replace("||", " or "), {"__builtins__": {}})
        matches = list(re.finditer(r"\$\{\{(.*?)\}\}", expression))
        if len(matches) == 1 and matches[0].group() == expression.strip():
            return evaluate(matches[0])
        return re.sub(r"\$\{\{(.*?)\}\}", lambda match: str(evaluate(match)), expression)

    def test_only_weekly_and_required_explicit_sha_dispatch_trigger_hosted_native(self):
        workflow = self.workflow()
        # Quote on so YAML 1.1 readers also retain the GitHub event mapping key.
        events = workflow.split('"on":\n', 1)[1].split("\npermissions:", 1)[0]
        self.assertEqual(set(re.findall(r"^  (\w+):", events, re.M)), {"schedule", "workflow_dispatch"})
        self.assertEqual(re.findall(r"cron: '([^']+)'", events), ["23 7 * * 1"])
        self.assertIn("      candidate_sha:", events)
        self.assertIn("        required: true\n        type: string", events)
        self.assertNotIn("pull_request:", events)
        self.assertNotIn("pull_request_target:", events)

    def test_full_helper_step_and_artifact_retention_are_unconditional(self):
        workflow = self.workflow()
        self.assertIn("name: issue516-loop-native\n", workflow)
        self.assertIn("    name: Loop continuation arm64 ASan and Release\n", workflow)
        self.assertIn("    timeout-minutes: 90\n", workflow)
        self.assertIn("permissions:\n  contents: read\n  pull-requests: read\n", workflow)
        self.assertNotRegex(workflow, r"(?m)^    if:|^\s+paths(?:-ignore)?:|continue-on-error:")
        step = workflow.split("      - name: Qualify submitted native workload and optimized guards\n", 1)[1]
        step, artifact = step.split("      - name: Preserve public synthetic CI evidence\n", 1)
        self.assertNotIn("if:", step)
        self.assertNotIn("steps.policy", workflow)
        self.assertNotIn("Classify complete PR", workflow)
        self.assertIn("set -euo pipefail", step)
        self.assertIn('env GITHUB_EVENT_PATH="$NATIVE_POLICY_DIR/helper-event.json"', step)
        self.assertIn('python3 .github/scripts/issue516-loop-native-ci.py | tee "$NATIVE_POLICY_DIR/native.log"', step)
        self.assertIn("if: always()", artifact)
        self.assertIn("uses: actions/upload-artifact@v4", artifact)
        self.assertIn("issue516-native-evidence-${{ github.run_id }}-${{ github.run_attempt }}", artifact)
        self.assertIn("/private/tmp/vtx-loop-native-ci-*", artifact)
        self.assertIn("/private/tmp/vtx-native-policy", artifact)

    def test_manual_and_scheduled_runs_cannot_cancel_one_another(self):
        workflow = self.workflow()
        group = re.search(r"\n      group: (.*)", workflow)[1]
        self.assertIn("      cancel-in-progress: false\n", workflow)
        groups = [self.expression(group, kind, run=run) for kind, run in
                  [("workflow_dispatch", "101"), ("workflow_dispatch", "102"), ("schedule", "103")]]
        self.assertEqual(len(set(groups)), len(groups))
        self.assertEqual(groups[0], "issue516-loop-native-full-101")

    def test_checkout_expression_selects_candidate_or_exact_scheduled_sha(self):
        workflow = self.workflow()
        expression = re.search(r"NATIVE_SOURCE_SHA: (.*)", workflow)[1]
        self.assertEqual(self.expression(expression, "workflow_dispatch", candidate=HEAD), HEAD)
        self.assertEqual(self.expression(expression, "schedule", candidate=BASE), WORKFLOW)
        self.assertNotIn("github.event.pull_request", workflow)
        self.assertIn("ref: ${{ env.NATIVE_SOURCE_SHA }}", workflow)

    def test_ordinary_pr_checks_and_default_worker_remain_active_and_r1_retired(self):
        basic = (ROOT / ".github/workflows/basic-checks.yml").read_text()
        self.assertIn("  pull_request:\n    branches: [main]", basic)
        for name in ["macos-checks:", "rowstack1-arm64-asan:", "Run tracked private/artifact leak scan",
                     "Run Python tool tests", "Run unit tests", "Run core parser tests", "Run render tool tests"]:
            self.assertIn(name, basic)
        self.assertIn("-enableAddressSanitizer YES", basic)
        self.assertIn("-only-testing:VoodooTrackerXTests/PlaybackEngineTests/"
                      "testProductionPreparationDefaultOriginEventsAndNativePCMAreExactInBothModesAndRates", basic)
        self.assertNotIn("r1-arm64-lifetime-release:", basic)
        self.assertIn("    if: needs.scope.outputs.rowstack == 'true'", basic)
        self.assertIn("uses: ./.github/workflows/basic-checks.yml", self.workflow())

    def prepare(self, kind, *, candidate=HEAD, actual=None, source=None, ref="refs/heads/main", payload=None):
        match = re.search(r"python3 - <<'PY'\n(.*?)\n\s+PY", self.workflow(), re.S)
        self.assertIsNotNone(match)
        program = textwrap.dedent(match[1])
        directory = tempfile.TemporaryDirectory(prefix="vtx-policy-source-", dir="/private/tmp")
        self.addCleanup(directory.cleanup)
        root = Path(directory.name)
        event_payload = {"inputs": {"candidate_sha": candidate}} if payload is None else payload
        raw = json.dumps(event_payload).encode()
        (root / "event.json").write_bytes(raw)
        expected = WORKFLOW if kind == "schedule" else candidate
        env = {"GITHUB_EVENT_NAME": kind, "GITHUB_EVENT_PATH": str(root / "event.json"),
               "GITHUB_SHA": WORKFLOW, "GITHUB_REF": ref, "GITHUB_WORKFLOW_SHA": BASE,
               "NATIVE_SOURCE_SHA": expected if source is None else source, "NATIVE_POLICY_DIR": str(root)}
        with mock.patch.dict(os.environ, env), \
                mock.patch("subprocess.check_output", return_value=expected if actual is None else actual), \
                contextlib.redirect_stdout(io.StringIO()):
            try:
                exec(compile(program, "workflow-source-validation", "exec"), {})
            except (ValueError, KeyError, TypeError):
                self.assertFalse((root / "source.json").exists())
                self.assertFalse((root / "helper-event.json").exists())
                raise
        return root

    def test_schedule_manual_and_tagged_dispatch_keep_exact_source_and_original_event(self):
        for kind, ref, expected in [("schedule", "refs/heads/main", WORKFLOW),
                                    ("workflow_dispatch", "refs/heads/main", HEAD),
                                    ("workflow_dispatch", "refs/tags/example-rc", HEAD)]:
            root = self.prepare(kind, ref=ref)
            proof = json.loads((root / "source.json").read_text())
            self.assertEqual(proof, {"event": kind, "source_sha": expected, "event_sha": WORKFLOW,
                                    "workflow_sha": BASE, "original_event_sha256": hashlib.sha256((root / "event.json").read_bytes()).hexdigest()})
            envelope = json.loads((root / "helper-event.json").read_text())
            self.assertEqual(envelope, {"pull_request": {"head": {"sha": expected}}, "native_source": proof})
            report = json.loads((root / "classification.json").read_text())
            self.assertTrue(report["required"])
            self.assertEqual(report["status"], "NATIVE_REQUIRED")
            self.assertEqual(report["reason"], "event-always-full")

    def test_malformed_missing_or_non_sha_manual_inputs_cannot_attest(self):
        for candidate in ["", "main", "refs/tags/example-rc", "a" * 39, "a" * 41, "A" * 40, HEAD + "\n"]:
            with self.subTest(candidate=candidate), self.assertRaises((ValueError, KeyError)):
                self.prepare("workflow_dispatch", candidate=candidate)
        for payload in [{}, {"inputs": {}}, {"inputs": {"candidate_sha": None}}, {"inputs": {"candidate_sha": 123}}]:
            with self.subTest(payload=payload), self.assertRaises((ValueError, KeyError)):
                self.prepare("workflow_dispatch", payload=payload)

    def test_wrong_checkout_or_source_selection_cannot_attest(self):
        for kind in ["schedule", "workflow_dispatch"]:
            for actual in [BASE, ""]:
                with self.subTest(kind=kind, actual=actual), self.assertRaises(ValueError):
                    self.prepare(kind, actual=actual)
            with self.subTest(kind=kind), self.assertRaises(ValueError):
                self.prepare(kind, source=BASE)

    def test_schedule_ignores_payload_candidates_and_pr_or_other_events_are_refused(self):
        root = self.prepare("schedule", payload=event())
        self.assertEqual(json.loads((root / "source.json").read_text())["source_sha"], WORKFLOW)
        for kind in ["pull_request", "pull_request_target", "push", "release", "unknown"]:
            with self.subTest(kind=kind), self.assertRaises(ValueError):
                self.prepare(kind, payload=event())


if __name__ == "__main__":
    unittest.main()
