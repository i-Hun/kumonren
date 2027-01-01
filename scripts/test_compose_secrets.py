"""Check how Compose writes .env: closed to others, open hosts only when new."""

from pathlib import Path
import os
import shutil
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


class ComposeUpHostsTest(unittest.TestCase):
    def up(self, env, times=1):
        """Runs the real up.sh over this .env and returns the file after each run."""
        with tempfile.TemporaryDirectory() as work:
            work = Path(work)
            compose = work / "compose"
            compose.mkdir()
            for name in ("up.sh", "secrets.sh"):
                shutil.copy(ROOT / "deploy/compose" / name, compose)
            docker = work / "bin/docker"
            docker.parent.mkdir()
            docker.write_text("#!/bin/sh\n")
            docker.chmod(0o755)
            if env is not None:
                (compose / ".env").write_text(env)
            environ = dict(os.environ, PATH=f"{docker.parent}:{os.environ['PATH']}")
            environ.pop("KUMONREN_MODEL", None)
            files = []
            for _ in range(times):
                done = subprocess.run(["sh", compose / "up.sh"], env=environ,
                                      capture_output=True, text=True, timeout=60)
                self.assertEqual(done.returncode, 0, done.stderr)
                files.append((compose / ".env").read_text())
            return files

    def hosts(self, env):
        return [line for line in env.splitlines() if line.startswith("SANDBOX_HOSTS=")]

    def test_new_env_gets_code_and_package_hosts(self):
        for env in (None, ""):
            with self.subTest(env=env):
                [line] = self.hosts(self.up(env)[0])
                listed = line.removeprefix("SANDBOX_HOSTS=").split(",")
                self.assertIn("github.com", listed)
                self.assertIn("pypi.org", listed)

    def test_existing_env_without_the_line_stays_closed(self):
        after = self.up("KUMONREN_MODEL=own-model\n")[0]
        self.assertEqual(self.hosts(after), ["SANDBOX_HOSTS="])

    def test_value_of_the_user_stays(self):
        for value in ("", "git.example.com"):
            with self.subTest(value=value):
                after = self.up(f"SANDBOX_HOSTS={value}\n")[0]
                self.assertEqual(self.hosts(after), [f"SANDBOX_HOSTS={value}"])

    def test_second_run_changes_nothing(self):
        for env in (None, "KUMONREN_MODEL=own-model\n"):
            with self.subTest(env=env):
                first, second = self.up(env, times=2)
                self.assertEqual(first, second)


if __name__ == "__main__":
    unittest.main()
