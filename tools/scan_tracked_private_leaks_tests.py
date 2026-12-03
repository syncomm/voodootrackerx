import shutil
import subprocess
import tempfile
import unittest
from pathlib import Path


SCRIPT_PATH = Path(__file__).resolve().parents[1] / "scripts" / "scan-tracked-private-leaks.sh"


class ScanTrackedPrivateLeaksTests(unittest.TestCase):
    def test_allows_reviewed_public_tracker_fixtures(self):
        with self.make_repo() as repo:
            for path in [
                "tests/fixtures/minimal.xm",
                "tests/reference-xm/generated/basic-instrument-sample.xm",
                "tests/reference-xm/generated/multi-pattern-loop-boundary.xm",
                "tests/reference-xm/generated/instrument-sustained-defaults.xm",
                "tests/reference-xm/generated/instrument-metadata-matrix.xm",
                "tests/reference-xm/generated/instrument-envelopes-keymap.xm",
                "tests/reference-xm/generated/instrument-autovibrato-composition-linear.xm",
                "tests/reference-xm/generated/instrument-autovibrato-composition-amiga.xm",
                "tests/reference-xm/generated/instrument-autovibrato-musical-study-linear.xm",
                "tests/reference-xm/generated/instrument-autovibrato-musical-study-amiga.xm",
                "tests/reference-xm/generated/fxx-timing.xm",
                "tests/reference-xm/generated/portamento-scaling-linear.xm",
                "tests/reference-xm/generated/portamento-scaling-amiga.xm",
                "tests/reference-xm/generated/tremolo-effects.xm",
                "tests/reference-xm/generated/vibrato-semantics.xm",
                "tests/reference-xm/generated/amiga-vibrato.xm",
                "tests/reference-xm/generated/effect-memory.xm",
                "tests/reference-xm/generated/envelope-release-fadeout-timing.xm",
                "tests/reference-xm/generated/instrument-only-volume-semantics.xm",
                "tests/reference-xm/generated/empty-slot-playback-state.xm",
                "tests/reference-xm/generated/note-only-routing.xm",
                "tests/reference-xm/generated/volume-column-slide-timing.xm",
                "tests/reference-xm/generated/volume-column-pan-slide-timing.xm",
                "tests/reference-xm/generated/vibrato-empty-route-state.xm",
                "tests/reference-xm/generated/volume-column-vibrato.xm",
                "tests/reference-xm/generated/global-volume-slide-timing.xm",
                "tests/reference-xm/generated/global-volume-slide-memory.xm",
                "tests/reference-xm/generated/authored-bxx-fade-v1.xm",
                "tests/reference-xm/generated/global-volume-publication.xm",
                "tests/reference-xm/generated/cold-a00-output-restoration.xm",
                "tests/reference-xm/generated/cold-600-local-publication.xm",
                "tests/reference-xm/generated/cold-500-local-publication.xm",
                "tests/reference-xm/generated/e90-row-entry-retrigger.xm",
                "tests/reference-xm/generated/rxy-counter-timing-carry.xm",
                "tests/reference-xm/generated/delayed-instrument-only-edx.xm",
                "tests/reference-xm/generated/noteoff-kxx-precedence.xm",
                "tests/reference-xm/generated/masked-zero-kxx-v1.xm",
                "tests/reference-xm/generated/pure-delayed-keyoff-v1-minimal-linear.xm",
                "tests/reference-xm/generated/pure-delayed-keyoff-v1-minimal-amiga.xm",
                "tests/reference-xm/generated/pure-delayed-keyoff-v1-held-linear.xm",
                "tests/reference-xm/generated/pure-delayed-keyoff-v1-held-amiga.xm",
                "tests/reference-xm/generated/linear-arpeggio-ordering.xm",
                "tests/reference-xm/generated/amiga-arpeggio-ordering.xm",
                "tests/reference-xm/generated/regular-portamento-memory-admission.xm",
                "tests/reference-xm/generated/amiga-portamento-up.xm",
                "tests/reference-xm/generated/amiga-tone-portamento-consumers.xm",
                "tests/reference-xm/generated/ordinary-trigger-tone-target-lifetime.xm",
                "tests/reference-xm/generated/tone-portamento-direction-latch.xm",
                "tests/reference-xm/generated/amiga-fine-extra-fine-finetune.xm",
                "tests/reference-xm/generated/cold-tone-portamento-initialization.xm",
                "tests/reference-xm/generated/tone-portamento-retained-source-reset.xm",
                "tests/fixtures/minimal.mod",
            ]:
                self.write_file(repo, path, b"synthetic public fixture")
            self.git_add(repo)

            result = self.run_scan(repo)

            self.assertEqual(result.returncode, 0, result.stderr)
            self.assertIn("passed", result.stdout)

    def test_rejects_tracked_generated_artifact_paths(self):
        with self.make_repo() as repo:
            self.write_file(repo, "reports/candidate.wav", b"RIFF")
            self.git_add(repo)

            result = self.run_scan(repo)

            self.assertNotEqual(result.returncode, 0)
            self.assertIn("candidate.wav", result.stderr)
            self.assertIn("artifact", result.stderr)

    def test_rejects_unapproved_tracked_tracker_modules(self):
        with self.make_repo() as repo:
            self.write_file(repo, "tests/private-module.xm", b"synthetic")
            self.write_file(repo, "tests/reference-xm/generated/masked-zero-kxx-v2.xm", b"synthetic")
            self.git_add(repo)

            result = self.run_scan(repo)

            self.assertNotEqual(result.returncode, 0)
            self.assertIn("tests/private-module.xm", result.stderr)
            self.assertIn("masked-zero-kxx-v2.xm", result.stderr)
            self.assertIn("allowlist", result.stderr)

    def test_rejects_tracked_private_marker_content(self):
        with self.make_repo() as repo:
            private_path = "/" + "Users" + "/maintainer/private-module.xm"
            self.write_file(repo, "notes.txt", f"input={private_path}\n".encode("utf-8"))
            self.git_add(repo)

            result = self.run_scan(repo)

            self.assertNotEqual(result.returncode, 0)
            self.assertIn("notes.txt:1", result.stderr)
            self.assertIn("blocked marker", result.stderr)

    def test_ignores_untracked_local_outputs(self):
        with self.make_repo() as repo:
            self.write_file(repo, ".gitignore", b".gstack/\n*.profraw\n")
            self.write_file(repo, "README.md", b"public")
            self.git_add(repo)
            self.write_file(repo, ".gstack/browse-audit.jsonl", b"local")
            self.write_file(repo, "default.profraw", b"local")

            result = self.run_scan(repo)

            self.assertEqual(result.returncode, 0, result.stderr)

    def make_repo(self):
        return TemporaryGitRepo()

    def run_scan(self, repo):
        return subprocess.run(
            ["bash", "scripts/scan-tracked-private-leaks.sh"],
            cwd=repo,
            text=True,
            stdout=subprocess.PIPE,
            stderr=subprocess.PIPE,
            check=False,
        )

    def git_add(self, repo):
        subprocess.run(["git", "add", "."], cwd=repo, check=True, stdout=subprocess.PIPE, stderr=subprocess.PIPE)

    def write_file(self, repo, relative_path, data):
        path = Path(repo) / relative_path
        path.parent.mkdir(parents=True, exist_ok=True)
        path.write_bytes(data)


class TemporaryGitRepo:
    def __enter__(self):
        self._temp = tempfile.TemporaryDirectory()
        self.path = Path(self._temp.name)
        (self.path / "scripts").mkdir()
        shutil.copy2(SCRIPT_PATH, self.path / "scripts" / "scan-tracked-private-leaks.sh")
        subprocess.run(["git", "init", "-q"], cwd=self.path, check=True, stdout=subprocess.PIPE, stderr=subprocess.PIPE)
        return self.path

    def __exit__(self, exc_type, exc, tb):
        self._temp.cleanup()


if __name__ == "__main__":
    unittest.main()
