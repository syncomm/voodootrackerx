import contextlib
import copy
import importlib.util
import hashlib
import io
import json
import os
from pathlib import Path
import re
import tempfile
import textwrap
import unittest
from unittest import mock


ROOT = Path(__file__).resolve().parents[1]
SPEC = importlib.util.spec_from_file_location("native_workload_policy", ROOT / ".github/scripts/native-workload-policy.py")
POLICY = importlib.util.module_from_spec(SPEC)
SPEC.loader.exec_module(POLICY)
HEAD, BASE, WORKFLOW = "a" * 40, "b" * 40, "c" * 40


def event():
    return {"number": 7, "pull_request": {"head": {"sha": HEAD}, "base": {"sha": BASE}}}


def file(path, status="modified", old=None):
    return {"filename": path, "status": status, **({"previous_filename": old} if old else {})}


class ClassificationTests(unittest.TestCase):
    def classify(self, files, *, count=None, final=None, pages=None, pinned=None):
        metadata = {"head": {"sha": HEAD}, "base": {"sha": BASE},
                    "changed_files": len(files) if count is None else count}
        chunks = [files[i:i + 100] for i in range(0, len(files), 100)] if pages is None else pages
        comparison = {"base_commit": {"sha": BASE}, "total_commits": 2,
                      "commits": [{"sha": "d" * 40}, {"sha": HEAD}], "files": files}
        fetch = mock.Mock(side_effect=[metadata, *chunks, final or copy.deepcopy(metadata),
                                      comparison if pinned is None else pinned])
        return POLICY.classify("pull_request", event(), HEAD, fetch)

    def test_documentation_allowlist_and_all_relevant_roots(self):
        for path in ["README.md", "docs/guide.md", "docs/design/contract.md"]:
            with self.subTest(path=path):
                result = self.classify([file(path)])
                self.assertEqual(result["status"], "NATIVE_NOT_REQUIRED")
                self.assertTrue(result["files_complete"])
                self.assertTrue(result["immutable_diff_verified"])
        for path in ["app/README.md", "app/Engine.swift", "core/parser.c", "Package.swift",
                     ".github/README.md", ".github/workflows/issue516-loop-native.yml",
                     ".github/scripts/issue516-loop-native-ci.py",
                     ".github/scripts/native-workload-policy.py", "tools/native_workload_policy_tests.py",
                     "tests/reference-xm/fixture.xm", "scripts/check.sh", ".swift-version", "AGENTS.md",
                     "art/logo.png", "unknown.md", "docs/tool.py", "docs/input.xm", "docs/../app/a.md",
                     "/docs/a.md", "docs//a.md", "docs/a\n.md", "docs\\a.md"]:
            with self.subTest(path=path):
                self.assertTrue(self.classify([file(path)])["required"])
        self.assertTrue(self.classify([file("README.md"), file("core/mixer.c")])["required"])

    def test_renames_check_both_paths_and_deletes_keep_their_identity(self):
        for new, old, required in [("docs/new.md", "docs/old.md", False),
                                   ("docs/new.md", "app/old.md", True),
                                   ("app/new.md", "docs/old.md", True)]:
            result = self.classify([file(new, "renamed", old)])
            self.assertEqual(result["required"], required)
            self.assertEqual(result["changed_files"][0]["previous_filename"], old)
        self.assertTrue(self.classify([file("docs/new.md", "renamed")])["required"])
        self.assertFalse(self.classify([file("docs/old.md", "removed")])["required"])
        self.assertTrue(self.classify([file("core/old.c", "removed")])["required"])

    def test_complete_paginated_multi_commit_pr_not_only_last_commit(self):
        for count in [1, 100, 101, 201]:
            with self.subTest(count=count):
                rows = [file(f"docs/{i}.md") for i in range(count)]
                self.assertFalse(self.classify(rows)["required"])
                rows[0] = file("core/changed-in-earlier-commit.c")
                self.assertTrue(self.classify(rows)["required"])

    def test_missing_partial_duplicate_malformed_or_changed_api_data_requires_full(self):
        rows = [file("docs/a.md")]
        for count in [0, -1, True, 3001, "1"]:
            with self.subTest(count=count):
                self.assertTrue(self.classify(rows, count=count)["required"])
        for pages in [[], [[]], [[file("docs/a.md")], []], [None]]:
            self.assertTrue(self.classify(rows * 2, count=2, pages=pages)["required"])
        self.assertTrue(self.classify(rows * 2)["required"])
        for malformed in [{}, {"filename": "docs/a.md"}, file("docs/a.md", "unknown")]:
            self.assertTrue(self.classify([malformed])["required"])
        for final in [{"head": {"sha": WORKFLOW}, "base": {"sha": BASE}, "changed_files": 1},
                      {"head": {"sha": HEAD}, "base": {"sha": WORKFLOW}, "changed_files": 1},
                      {"head": {"sha": HEAD}, "base": {"sha": BASE}, "changed_files": 2}]:
            self.assertTrue(self.classify(rows, final=final)["required"])
        for response in [{}, None, {"head": {"sha": WORKFLOW}}, OSError("API unavailable")]:
            fetch = mock.Mock(side_effect=response if isinstance(response, Exception) else [response])
            self.assertTrue(POLICY.classify("pull_request", event(), HEAD, fetch)["required"])
        self.assertTrue(POLICY.classify("pull_request", {}, HEAD, mock.Mock())["required"])

    def test_non_pr_events_always_require_full_without_a_change_list(self):
        fetch = mock.Mock(side_effect=AssertionError("must not query files"))
        for kind in ["schedule", "workflow_dispatch", "release", "push", "unknown"]:
            self.assertTrue(POLICY.classify(kind, {}, HEAD, fetch)["required"])
        fetch.assert_not_called()

    def test_live_head_away_and_back_or_truncated_immutable_comparison_cannot_skip(self):
        original = {"base_commit": {"sha": BASE}, "total_commits": 1,
                    "commits": [{"sha": HEAD}], "files": [file("core/real-change.c")]}
        for field, value in [("files", [file("core/real-change.c")]), ("files", []),
                             ("base_commit", {"sha": WORKFLOW}), ("commits", [{"sha": WORKFLOW}]),
                             ("total_commits", 301), ("total_commits", True)]:
            pinned = {**original, "files": [file("docs/live-page.md")], field: value}
            self.assertTrue(self.classify([file("docs/live-page.md")], pinned=pinned)["required"])
        self.assertTrue(self.classify([file(f"docs/{i}.md") for i in range(301)])["required"])

    def test_decoder_paths_only_trigger_review_after_verified_immutable_scope(self):
        helper = file(".github/scripts/issue516-loop-native-ci.py")
        tests = file("tools/issue516_native_ci_tests.py")
        notes = file("docs/native-qualification.md")
        for rows in ([helper, tests], [helper, tests, notes]):
            result = self.classify(rows)
            self.assertTrue(result["required"])
            self.assertEqual(result["status"], "NATIVE_REQUIRED")
            self.assertTrue(result["immutable_diff_verified"])
            self.assertEqual(result["reason"], "decoder-paths-require-independent-review")
        for rows in (
            [helper], [tests, notes], [helper, tests, file("docs/other.md")],
            [helper, tests, file(".github/workflows/basic-checks.yml")],
            [helper, tests, file(".github/scripts/native-workload-policy.py")],
            [helper, tests, file("app/VoodooTrackerX/Source.swift")],
            [helper, tests, file("tests/reference-xm/fixture.xm")],
            [helper, {**tests, "status": "added"}],
            [helper, file(tests["filename"], "renamed", "tools/old_tests.py")],
        ):
            with self.subTest(rows=rows):
                result = self.classify(rows)
                self.assertTrue(result["required"])
                self.assertNotEqual(result["reason"], "decoder-paths-require-independent-review")
        for options in ({"pinned": {"files": [helper]}}, {"count": 3}):
            result = self.classify([helper, tests], **options)
            self.assertTrue(result["required"])
            self.assertFalse(result["immutable_diff_verified"])

    def test_cli_writes_truthful_decision_output_report_and_summary(self):
        with tempfile.TemporaryDirectory(prefix="vtx-policy-cli-", dir="/private/tmp") as directory:
            root = Path(directory)
            (root / "event.json").write_text(json.dumps(event()))
            metadata = {"head": {"sha": HEAD}, "base": {"sha": BASE}, "changed_files": 1}
            pinned = {"base_commit": {"sha": BASE}, "total_commits": 1,
                      "commits": [{"sha": HEAD}], "files": [file("docs/a.md")]}
            env = {"GITHUB_EVENT_NAME": "pull_request", "GITHUB_EVENT_PATH": str(root / "event.json"),
                   "NATIVE_SOURCE_SHA": HEAD, "NATIVE_POLICY_DIR": str(root),
                   "GITHUB_OUTPUT": str(root / "output"), "GITHUB_STEP_SUMMARY": str(root / "summary")}
            with mock.patch.dict(os.environ, env), mock.patch.object(POLICY, "api_get",
                    side_effect=[metadata, [file("docs/a.md")], metadata, pinned]), \
                    mock.patch.object(POLICY.subprocess, "check_output", return_value=HEAD), \
                    contextlib.redirect_stdout(io.StringIO()):
                POLICY.main()
            report = json.loads((root / "classification.json").read_text())
            self.assertFalse(report["required"])
            self.assertEqual(report["source_sha"], HEAD)
            self.assertEqual((root / "output").read_text(), "required=false\n")
            self.assertIn("No native tests executed", (root / "summary").read_text())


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
        self.assertIn("if: github.event_name == 'pull_request' && github.event.pull_request.number == 551", basic)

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
