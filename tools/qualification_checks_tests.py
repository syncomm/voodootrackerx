import contextlib
import importlib.util
import io
import json
import os
from pathlib import Path
import plistlib
import tempfile
import unittest
from unittest import mock

ROOT = Path(__file__).resolve().parents[1]
SPEC = importlib.util.spec_from_file_location("qualification_checks", ROOT / ".github/scripts/qualification-checks.py")
CHECKS = importlib.util.module_from_spec(SPEC)
SPEC.loader.exec_module(CHECKS)


class FocusedImageTests(unittest.TestCase):
    case = "RuntimeLoopNativeEarlyEditPCMTests/testWarmEarlyEditMatchesExpandedPCMAtBothRatesAndModes"
    asan = "@rpath/libclang_rt.asan_osx_dynamic.dylib"

    def setUp(self):
        temporary = tempfile.TemporaryDirectory(prefix="vtx-focused-image-", dir="/private/tmp")
        self.addCleanup(temporary.cleanup)
        self.root = Path(temporary.name)
        self.launcher = self.root / CHECKS.APP_IMAGE.relative_to(CHECKS.PRODUCTS)
        self.tests = self.root / CHECKS.TESTS_IMAGE.relative_to(CHECKS.PRODUCTS)
        self.dylib = self.launcher.with_suffix(".debug.dylib")
        self.run_file = self.root / "VoodooTrackerX.xctestrun"
        self.install_name = f"@rpath/{self.dylib.name}"
        target = {"TestBundlePath": "__TESTROOT__/Debug/VoodooTrackerXTests.xctest"}
        self.run_file.write_bytes(plistlib.dumps({"TestConfigurations": [{"TestTargets": [target]}]}))
        for binary in (self.launcher, self.tests):
            binary.parent.mkdir(parents=True)
            binary.write_text(binary.name)
            bundle_info = binary.parents[1] / "Info.plist"
            bundle_info.write_bytes(plistlib.dumps({"CFBundleExecutable": binary.name}))
        self.commands = {binary: self.load("LC_LOAD_DYLIB", "name", self.asan)
                         for binary in (self.launcher, self.tests)}
        self.section = "0000000100003ce5\t" + self.dylib.name.encode().hex(" ")
        patches = mock.patch.multiple(CHECKS, PRODUCTS=self.root, APP_IMAGE=self.launcher, TESTS_IMAGE=self.tests)
        patches.start()
        self.addCleanup(patches.stop)
        output = mock.patch.object(CHECKS, "output", side_effect=self.macho_output)
        output.start()
        self.addCleanup(output.stop)

    def load(self, command, field, value):
        return f"Load command 1\n    cmd {command}\n    cmdsize 32\n    {field} {value} (offset 12)\n"

    def split(self):
        self.dylib.write_text(self.dylib.name)
        self.commands[self.launcher] = ("  sectname __debug_dylib\n   segname __TEXT\n" +
            self.load("LC_LOAD_DYLIB", "name", self.install_name) +
            self.load("LC_RPATH", "path", "@executable_path") +
            self.load("LC_RPATH", "path", "@executable_path/../Frameworks"))
        self.commands[self.dylib] = (self.load("LC_ID_DYLIB", "name", self.install_name) +
                                    self.load("LC_LOAD_DYLIB", "name", self.asan))

    def macho_output(self, _xcrun, tool, *arguments):
        path = Path(arguments[-1])
        if tool == "lipo":
            return "arm64"
        if tool == "nm":
            return "___asan_init"
        self.assertEqual(tool, "otool")
        if "-s" in arguments:
            return self.section
        return self.commands[path]

    def check(self, execute=None):
        with mock.patch.object(CHECKS, "execute", side_effect=execute) as xcode, \
             mock.patch.object(CHECKS, "check_source") as source, \
             mock.patch.object(CHECKS, "test_result", return_value=([self.case], {"count": 1})):
            result, images = CHECKS.focused_app_check(
                {}, ["build-command"], ["test-command"], [self.case], self.root / "case.xcresult",
                arch="arm64", native=True, asan=True)
        self.assertEqual(source.call_count, 3)
        self.assertEqual(xcode.call_args_list, [
            mock.call(["build-command", "build-for-testing"]),
            mock.call(["test-command", "-xctestrun", str(self.run_file), "-resultBundlePath",
                       str(self.root / "case.xcresult"), f"-only-testing:{CHECKS.APP}/{self.case}",
                       "test-without-building"]),
        ])
        self.assertEqual(result, {"count": 1})
        return images

    def test_sanitized_split_and_unsplit_images_bind_the_executed_plan(self):
        for split in (False, True):
            with self.subTest(split=split):
                if split:
                    self.split()
                images = self.check()
                code = self.dylib if split else self.launcher
                self.assertEqual(images["app_code"], {"path": str(code.relative_to(self.root)),
                                                      "sha256": CHECKS.file_sha(code)})
                self.assertEqual(images["binaries"], [CHECKS.file_sha(self.launcher), CHECKS.file_sha(self.tests)])
                self.assertEqual(images["xctestrun"], CHECKS.file_sha(self.run_file))

    def test_arm64_dylib_path_decodes_words_and_trailing_bytes(self):
        self.split()
        section = ("0000000100003387\t646f6f56 72546f6f 656b6361 642e5872\n"
                   "0000000100003397\t67756265 6c79642e 69 62")
        self.section = section
        self.check()
        for original, changed in (("646f6f56", "646f6f57"), ("69 62", "62 69")):
            with self.subTest(changed=changed):
                self.section = section.replace(original, changed)
                with self.assertRaisesRegex(ValueError, "path does not match"):
                    self.check()
        self.section = section.replace("69 62", "6962")
        with self.assertRaisesRegex(ValueError, "word size"):
            self.check()

    def test_rejects_unrelated_and_unsanitized_dylibs(self):
        self.dylib.touch()
        with self.assertRaisesRegex(ValueError, "associated"):
            self.check()
        self.split()
        section = self.section
        self.section = "0000000100003ce5\t" + b"Unrelated.debug.dylib".hex(" ")
        with self.assertRaisesRegex(ValueError, "path does not match"):
            self.check()
        self.section = section
        self.commands[self.dylib] = self.load("LC_ID_DYLIB", "name", self.install_name)
        self.commands[self.launcher] += self.load("LC_LOAD_DYLIB", "name", self.asan)
        with self.assertRaisesRegex(ValueError, "ASan linkage.*debug.dylib"):
            self.check()
        self.split()
        self.commands[self.tests] = self.load("LC_LOAD_DYLIB", "name", self.asan + ".unrelated")
        with self.assertRaisesRegex(ValueError, "ASan linkage.*Tests"):
            self.check()

    def test_rejects_missing_and_ambiguous_focused_inputs(self):
        self.split()
        self.dylib.unlink()
        with self.assertRaisesRegex(ValueError, "missing application Debug dylib"):
            self.check()
        self.split()
        extra = self.dylib.with_name("Unrelated.debug.dylib")
        extra.touch()
        with self.assertRaisesRegex(ValueError, "unrelated or ambiguous"):
            self.check()
        extra.unlink()
        another_resolution = self.launcher.parent.parent / "Frameworks" / self.dylib.name
        another_resolution.parent.mkdir()
        another_resolution.touch()
        with self.assertRaisesRegex(ValueError, "resolution is missing or ambiguous"):
            self.check()
        another_resolution.unlink()
        self.run_file.with_name("VoodooTrackerX-other.xctestrun").touch()
        with self.assertRaisesRegex(ValueError, "ambiguous Xcode test plan"):
            self.check()

    def test_rejects_changed_image_or_plan_identity(self):
        self.split()
        for path in (self.launcher, self.dylib, self.tests, self.run_file):
            with self.subTest(path=path.name):
                original = path.read_bytes()
                def replace_after_launch(argv):
                    if argv[-1] == "test-without-building":
                        replacement = path.with_suffix(".replacement")
                        replacement.write_bytes(original)
                        replacement.replace(path)

                with self.assertRaisesRegex(ValueError, "image or plan changed during execution"):
                    self.check(replace_after_launch)

    def test_rejects_change_during_inspection(self):
        self.split()
        verify = CHECKS.verify_focused_images

        def inspect(paths, *args, **kwargs):
            verify(paths, *args, **kwargs)
            paths["app_code"].write_text("changed after inspection")

        with mock.patch.object(CHECKS, "verify_focused_images", side_effect=inspect), \
             self.assertRaisesRegex(ValueError, "image or plan changed during inspection"):
            self.check()

    def test_rejects_non_native_app_code(self):
        self.split()

        def output(*args):
            if args[1] == "lipo" and Path(args[-1]) == self.dylib:
                return "x86_64 arm64"
            return self.macho_output(*args)

        with mock.patch.object(CHECKS, "output", side_effect=output), \
             self.assertRaisesRegex(ValueError, "non-native image"):
            self.check()

    def test_rejects_plan_bound_to_another_xctest_bundle(self):
        bundle_info = self.tests.parents[1] / "Info.plist"
        original = bundle_info.read_bytes()
        bundle_info.write_bytes(plistlib.dumps({"CFBundleExecutable": "Unrelated"}))
        with self.assertRaisesRegex(ValueError, "bundle executable does not match"):
            self.check()
        bundle_info.write_bytes(original)
        self.run_file.write_bytes(plistlib.dumps({"TestConfigurations": [
            {"TestTargets": [{"TestBundlePath": "__TESTROOT__/Debug/Unrelated.xctest"}]}]}))
        with self.assertRaisesRegex(ValueError, "does not identify"):
            self.check()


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
