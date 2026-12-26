"""The version that commit messages ask for."""
import os
import pathlib
import subprocess
import tempfile
import unittest

SCRIPT = pathlib.Path(__file__).resolve().parent / "next-version.sh"


class NextVersion(unittest.TestCase):
    def next(self, tag, *messages):
        with tempfile.TemporaryDirectory() as folder:
            env = {**os.environ, "GIT_CONFIG_GLOBAL": os.devnull, "GIT_CONFIG_SYSTEM": os.devnull}

            def git(*args):
                identity = ["-c", "user.name=t", "-c", "user.email=t@example.com"]
                subprocess.run(["git", *identity, *args], cwd=folder, env=env, check=True, capture_output=True)

            git("init")
            git("commit", "--allow-empty", "-m", "feat!: before the tag")
            if tag:
                git("tag", tag)
            for message in messages:
                git("commit", "--allow-empty", "-m", message)
            return subprocess.run(
                [SCRIPT], cwd=folder, env=env, check=True, capture_output=True, text=True
            ).stdout.strip()

    def test_the_first_version(self):
        self.assertEqual(self.next(None, "module: a step"), "v0.1.0")

    def test_no_version_without_a_reason(self):
        self.assertEqual(self.next("v0.1.0"), "")
        self.assertEqual(self.next("v0.1.0", "docs: a word", "docs: feat: not a type", "a fix: neither", "ci, bench: a"), "")

    def test_fix_and_perf_are_a_patch(self):
        self.assertEqual(self.next("v0.1.9", "fix: a", "docs: b"), "v0.1.10")
        self.assertEqual(self.next("v1.2.3", "perf(storage): a"), "v1.2.4")

    def test_what_people_run_to_test_and_measure_is_a_patch(self):
        self.assertEqual(self.next("v0.1.0", "bench: a", "docs: b"), "v0.1.1")
        self.assertEqual(self.next("v0.1.0", "bench, ci: a"), "v0.1.1")
        self.assertEqual(self.next("v0.1.0", "checker(planted): a"), "v0.1.1")

    def test_feat_wins_over_fix(self):
        self.assertEqual(self.next("v0.1.2", "feat(module): a", "fix: b"), "v0.2.0")

    def test_a_break_is_minor_before_1_and_major_after(self):
        self.assertEqual(self.next("v0.1.2", "fix(worker)!: a"), "v0.2.0")
        self.assertEqual(self.next("v1.1.2", "fix: a\n\nBREAKING CHANGE: b"), "v2.0.0")


if __name__ == "__main__":
    unittest.main()
