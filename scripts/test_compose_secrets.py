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
chmod() { stat -c %a .env >first; command chmod "$@"; }
add_secrets
cat first
stat -c %a .env
umask
"""


class ComposeSecretsTest(unittest.TestCase):
    def test_env_is_closed_from_the_start(self):
        with tempfile.TemporaryDirectory() as work:
            done = subprocess.run(["sh", "-eu", "-c", SCRIPT, "sh", ROOT / "deploy/compose/secrets.sh"],
                                  cwd=work, capture_output=True, text=True, timeout=60)
            self.assertEqual(done.returncode, 0, done.stderr)
            # The mask of the caller stays as it was.
            self.assertEqual(done.stdout.split(), ["600", "600", "0000"])


if __name__ == "__main__":
    unittest.main()
