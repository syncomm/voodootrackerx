import contextlib
import importlib.util
import io
import json
import os
from pathlib import Path
import tempfile
import unittest
from unittest import mock

ROOT = Path(__file__).resolve().parents[1]
SPEC = importlib.util.spec_from_file_location("qualification_checks", ROOT / ".github/scripts/qualification-checks.py")
CHECKS = importlib.util.module_from_spec(SPEC)
SPEC.loader.exec_module(CHECKS)


class ExecutionEvidenceTests(unittest.TestCase):
    def test_xcode_requires_exact_passing_roster_device_and_summary(self):
        case = "TrackerViewportTests/testExample"
        summary = dict(totalTestCount=1, passedTests=1, failedTests=0, skippedTests=0, expectedFailures=0)
        def run(names, summary_data=summary, architecture="arm64", statuses=None):
            tests = dict(devices=[{"architecture": architecture}], testNodes=[
                dict(nodeType="Test Case", nodeIdentifier=name + "()", result=status)
                for name, status in zip(names, statuses or ["Passed"] * len(names))
            ])
            with mock.patch.object(CHECKS, "output", side_effect=[json.dumps(summary_data), json.dumps(tests)]):
                return CHECKS.test_result("bundle", [case], arm64=True)

        self.assertEqual(run([case])[0], [case])
        for cases in ([], [case, case], ["TrackerViewportTests/testWrong"], [case, "TrackerViewportTests/testExtra"]):
            with self.assertRaises(ValueError):
                run(cases)
        for key in ("failedTests", "skippedTests", "expectedFailures"):
            with self.assertRaises(ValueError):
                run([case], {**summary, key: 1})
        with self.assertRaises(ValueError):
            run([case], architecture="x86_64")
        with self.assertRaises(ValueError):
            run([case], statuses=["Skipped"])

    def test_swiftpm_requires_exact_executed_names(self):
        case = "ModuleCoreTests/testExample"
        with tempfile.TemporaryDirectory(prefix="vtx-package-receipt-", dir="/private/tmp") as directory:
            log = Path(directory) / "test.log"
            line = "Test Case '-[ModuleCoreTests.ModuleCoreTests testExample]' passed (0.003 seconds).\n"
            end = "\t Executed 1 test, with 0 failures (0 unexpected)\n"
            log.write_text(line.replace("passed (0.003 seconds)", "started") + line + end)
            self.assertEqual(CHECKS.package_result(log, [case])["count"], 1)
            for contents in (end, line + line + end, line.replace("passed", "skipped") + end):
                log.write_text(contents)
                with self.assertRaises(ValueError):
                    CHECKS.package_result(log, [case])

    def test_summary_requires_job_execution_and_labels_scoped_exclusions(self):
        tree, sha = "a" * 40, "b" * 40
        profile = {"machine": "arm64"}
        plan = {"risk": "E", "source": sha, "tree": tree, "reason": "test"}
        def job(result, receipt=None):
            return {"result": result, "outputs": {"receipt": json.dumps(receipt)} if receipt else {}}
        valid_job = job("success", {"source": sha, "tree": tree, "profile": profile})
        needs = {"scope": {"result": "success", "outputs": {"plan": json.dumps(plan)}},
                 "macos-checks": valid_job, "rowstack1-arm64-asan": valid_job}
        with tempfile.TemporaryDirectory(prefix="vtx-summary-", dir="/private/tmp") as directory, \
             mock.patch.dict(os.environ, GITHUB_RUN_ID="1", GITHUB_RUN_ATTEMPT="1"):
            root = Path(directory)
            with contextlib.redirect_stdout(io.StringIO()):
                self.assertTrue(CHECKS.qualification_summary(needs, root))
                for result in ("success", "skipped", "failure"):
                    self.assertFalse(CHECKS.qualification_summary({**needs, "macos-checks": job(result)}, root))
            needs["scope"]["outputs"]["plan"] = json.dumps({**plan, "risk": "A"})
            needs.update({"macos-checks": job("skipped"), "rowstack1-arm64-asan": job("skipped")})
            with contextlib.redirect_stdout(io.StringIO()) as stdout:
                self.assertTrue(CHECKS.qualification_summary(needs, root))
                self.assertIn("unrun by scope", stdout.getvalue())

    def test_markdown_links_include_headings_anchors_and_references(self):
        links, anchors = CHECKS.markdown_parts(
            '# A heading\n# A heading\n<a id="stable"></a>\n'
            '[relative](other.md#a-heading)\n[ref]: <a%20file.md#stable>\n'
            '~~~\n[example](ignored.md)\n~~~\n'
        )
        self.assertEqual(links, ["other.md#a-heading", "a%20file.md#stable"])
        self.assertEqual(anchors, {"a-heading", "a-heading-1", "stable"})

    def test_documentation_rejects_new_incoming_link_failures(self):
        with mock.patch.object(CHECKS, "broken_links", side_effect=[{("README.md", "docs/gone.md#old")}, set()]):
            with contextlib.redirect_stderr(io.StringIO()), self.assertRaises(ValueError):
                CHECKS.check_docs("before", "after")


if __name__ == "__main__":
    unittest.main()
