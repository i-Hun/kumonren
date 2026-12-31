"""Check that secrets.sh of Compose never has .env open to other users."""

from pathlib import Path
import subprocess
import tempfile
import unittest


ROOT = Path(__file__).resolve().parents[1]

# Looks at the file before secrets.sh sets its permissions itself.
SCRIPT = """
umask 000
. "$1"
chmod() { ls -ld .env | cut -c1-10 >first; command chmod "$@"; }
add_secrets
cat first
ls -ld .env | cut -c1-10
umask
"""

# Where `set -e` is off, as in the middle of the && chain of manage.sh.
REFUSED = """
. "$1"
eval "$2() { return 1; }"
add_secrets && echo added
test ! -e .env || cat .env
"""


def run(script, work, *arguments):
    command = ["sh", "-eu", "-c", script, "sh", ROOT / "deploy/compose/secrets.sh"]
    return subprocess.run(command + list(arguments),
                          cwd=work, capture_output=True, text=True, timeout=60)


class ComposeSecretsTest(unittest.TestCase):
    def test_env_is_closed_from_the_start(self):
        with tempfile.TemporaryDirectory() as work:
            done = run(SCRIPT, work)
            self.assertEqual(done.returncode, 0, done.stderr)
            # The mask of the caller stays as it was.
            self.assertEqual(done.stdout.split(), ["-rw-------", "-rw-------", "0000"])

    def test_no_secret_goes_into_a_file_that_was_not_closed(self):
        for refused in ("touch", "chmod"):
            with self.subTest(refused), tempfile.TemporaryDirectory() as work:
                done = run(REFUSED, work, refused)
                self.assertEqual(done.stdout, "", done.stderr)
                self.assertEqual(done.returncode, 0, done.stderr)


if __name__ == "__main__":
    unittest.main()
