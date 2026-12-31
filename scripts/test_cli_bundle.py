"""Check where bundle.sh of the client compiles, without compiling."""

import os
from pathlib import Path
import subprocess
import tempfile
import unittest


ROOT = Path(__file__).resolve().parents[1]

# Compiled modules name the directory of `gleam export`. Record it and stop.
GLEAM = """#!/bin/sh
pwd -P >"$COMPILED_IN"
exit 3
"""


class ClientBundleTest(unittest.TestCase):
    def compiled_in(self, home, temporary):
        """The directory of the build, for these HOME and TMPDIR."""
        work = Path(self.enterContext(tempfile.TemporaryDirectory()))
        gleam = work / "gleam"
        gleam.write_text(GLEAM)
        gleam.chmod(0o700)
        env = dict(os.environ, HOME=str(home), TMPDIR=str(temporary),
                   COMPILED_IN=str(work / "directory"),
                   PATH=f"{work}:{os.environ['PATH']}")
        done = subprocess.run(["sh", ROOT / "deploy/cli/bundle.sh", work / "out"],
                              env=env, capture_output=True, text=True, timeout=60)
        self.assertEqual(done.returncode, 3, done.stderr)
        found = Path((work / "directory").read_text().strip())
        self.assertFalse(found.exists(), "the build directory stays behind")
        return found

    def test_builds_outside_home(self):
        base = Path(self.enterContext(tempfile.TemporaryDirectory())).resolve()
        home = base / "home"
        inside = home / "tmp"
        inside.mkdir(parents=True)
        link = base / "link"
        link.symlink_to(inside)
        for temporary in (inside, link):
            with self.subTest(temporary=temporary.name):
                found = self.compiled_in(home, temporary)
                self.assertFalse(found.is_relative_to(home), found)
                self.assertEqual(list(inside.iterdir()), [])

    def test_keeps_a_directory_outside_home(self):
        base = Path(self.enterContext(tempfile.TemporaryDirectory())).resolve()
        home, outside = base / "home", base / "outside"
        home.mkdir()
        outside.mkdir()
        self.assertTrue(self.compiled_in(home, outside).is_relative_to(outside))


if __name__ == "__main__":
    unittest.main()
