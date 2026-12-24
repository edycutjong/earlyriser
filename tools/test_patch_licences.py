"""python3 -m unittest discover tools"""
import importlib.util
import tempfile
import unittest
from pathlib import Path

spec = importlib.util.spec_from_file_location(
    "patch_licences", Path(__file__).with_name("patch-licences.py")
)
checks = importlib.util.module_from_spec(spec)
spec.loader.exec_module(checks)

# As virtax's own file has it: from the widest entry to the narrowest.
REUSE = """
version = 1
[[annotations]]
path = "**"
SPDX-License-Identifier = "PolyForm-Noncommercial-1.0.0 AND LicenseRef-Virtax-Small-Company-Exception"
[[annotations]]
path = ["worker/kernel/c/**", "worker/kernel/zig/**", "worker/kernel/Kbuild"]
SPDX-License-Identifier = "GPL-2.0-only"
[[annotations]]
path = "worker/kernel/c/abi.h"
SPDX-License-Identifier = "GPL-2.0-only OR MIT"
"""


def patch(*files):
    return "".join(f"diff --git a/{file} b/{file}\n--- a/{file}\n+++ b/{file}\n" for file in files)


class Problems(unittest.TestCase):
    def found(self, patches, listed=None):
        with tempfile.TemporaryDirectory() as directory:
            for name, text in patches.items():
                path = Path(directory, name)
                path.parent.mkdir(exist_ok=True)
                path.write_text(text)
            names = list(patches) if listed is None else listed
            return checks.problems(Path(directory), names, checks.licences(REUSE))

    def test_each_folder_takes_its_own_files(self):
        self.assertEqual(
            self.found(
                {
                    "module/1.patch": patch("worker/kernel/zig/Layer.zig", "worker/kernel/c/abi.h"),
                    "storage/2.patch": patch("worker/storage/src/memory.rs"),
                    "worker/3.patch": patch("worker/kernel/src/abi.rs"),
                }
            ),
            [],
        )

    def test_a_patch_over_both_licences_is_named(self):
        wrong = self.found({"module/1.patch": patch("worker/kernel/c/fault.c", "worker/kernel/src/abi.rs")})
        self.assertEqual(len(wrong), 1)
        self.assertIn("worker/kernel/src/abi.rs", wrong[0])

    def test_a_patch_in_the_wrong_folder_is_named_though_the_licence_is_the_same(self):
        self.assertEqual(
            self.found({"storage/1.patch": patch("worker/bin/src/work.rs")}),
            ["storage/1.patch: worker/bin/src/work.rs is no place for a patch of patches/storage/"],
        )

    def test_a_patch_outside_the_series_is_named(self):
        self.assertEqual(
            self.found({"module/1.patch": patch("worker/kernel/c/fault.c")}, listed=[]),
            ["module/1.patch: not in patches/series"],
        )


if __name__ == "__main__":
    unittest.main()
