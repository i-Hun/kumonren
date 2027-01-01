"""Check how Compose writes .env: closed to others, open hosts only when new."""

from pathlib import Path
import json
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


# Ends the run right after the first budget is written, as an interrupted one.
INTERRUPTED = """
add() {
  grep -q "^$1=" .env && return
  printf '%s=%s\\n' "$1" "$2" >>.env
  case $1 in *BUDGET_MICRO) exit 9 ;; esac
}
"""


def budgets(env):
    return [line for line in env.splitlines() if "BUDGET_MICRO=" in line]


def hosts(env):
    return [line for line in env.splitlines() if line.startswith("SANDBOX_HOSTS=")]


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


def server_calls(calls):
    return [call.split(" run server ")[1] for call in calls if " run server " in call]


class KeylessSearchTextTest(unittest.TestCase):
    def test_each_searches_and_reads_with_one_shared_key(self):
        for name in ("exa", "parallel", "keenable", "firecrawl"):
            with self.subTest(name):
                text = (ROOT / f"deploy/compose/web/{name}.json").read_text()
                server = json.loads(text)
                self.assertTrue(server["url"].startswith("https://"))
                self.assertEqual(server["key"], "shared")
                search, page = server["tools"]
                self.assertNotIn("opens", search)
                self.assertIn(page["opens"], page["input_schema"]["properties"])
                self.assertIn("goes to a company outside", search["description"])


class ComposeWebTest(unittest.TestCase):
    def web(self, word):
        """Runs the real web.sh and returns what it asked of `server`."""
        with tempfile.TemporaryDirectory() as work:
            compose = Path(work) / "compose"
            shutil.copytree(ROOT / "deploy/compose/web", compose / "web")
            for name in ("web.sh", "secrets.sh"):
                shutil.copy(ROOT / "deploy/compose" / name, compose)
            docker = Path(work) / "bin/docker"
            docker.parent.mkdir()
            docker.write_text(f'#!/bin/sh\necho "$*" >>"{work}/calls"\n')
            docker.chmod(0o755)
            environ = dict(os.environ, PATH=f"{docker.parent}:{os.environ['PATH']}")
            done = subprocess.run(["sh", compose / "web.sh", word], env=environ,
                                  capture_output=True, text=True, timeout=60)
            self.assertEqual(done.returncode, 0, done.stderr)
            return server_calls((Path(work) / "calls").read_text().splitlines())

    def test_one_search_service_switches_the_others_off(self):
        others = [f"off local company web-{name}"
                  for name in ("parallel", "keenable", "firecrawl")]
        for word in ("on", "exa"):
            with self.subTest(word):
                calls = self.web(word)
                self.assertEqual(
                    calls, ["publish local company web /dev/stdin",
                            "on local company web", *others])
        self.assertEqual(self.web("off"), ["off local company web", *others])

    def test_free_switches_every_keyless_search_on(self):
        on = [call for call in self.web("free") if call.startswith("on ")]
        self.assertEqual(
            on, [f"on local company {name}" for name in
                 ("web", "web-parallel", "web-keenable", "web-firecrawl")])


class ComposeUpHostsTest(unittest.TestCase):
    def up(self, env, times=1, refuse="never"):
        """Runs the real up.sh over this .env and returns the file after each run."""
        with tempfile.TemporaryDirectory() as work:
            work = Path(work)
            compose = work / "compose"
            compose.mkdir()
            shutil.copytree(ROOT / "deploy/compose/web", compose / "web")
            for name in ("up.sh", "secrets.sh"):
                shutil.copy(ROOT / "deploy/compose" / name, compose / name)
            docker = work / "bin/docker"
            docker.parent.mkdir()
            # Keeps what it was asked and what was given to `server publish`.
            docker.write_text(
                f'#!/bin/sh\necho "$*" >>"{work}/calls"\n'
                f'case "$*" in *"server publish"*) cat >>"{work}/sent" ;; esac\n'
                f'case "$*" in *"{refuse}"*) exit 1 ;; esac\n'
            )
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
            self.calls = (work / "calls").read_text().splitlines()
            sent = work / "sent"
            self.sent = sent.read_text() if sent.exists() else ""
            return files

    def test_new_env_gets_the_keyless_searches_once(self):
        first, second = self.up(None, times=2)
        self.assertIn("KUMONREN_WEB_SEARCH=exa", first.splitlines())
        self.assertEqual(first, second)
        names = ["web", "web-parallel", "web-keenable", "web-firecrawl"]
        self.assertEqual(
            server_calls(self.calls),
            [call for name in names for call in (
                f"publish local company {name} /dev/stdin",
                f"on local company {name}")])
        for address in ("mcp.exa.ai", "search.parallel.ai", "api.keenable.ai",
                        "mcp.firecrawl.dev"):
            self.assertIn(f"https://{address}/", self.sent)

    def test_existing_env_gets_no_web_search(self):
        after = self.up("KUMONREN_MODEL=own-model\n")[0]
        self.assertNotIn("KUMONREN_WEB_SEARCH", after)
        self.assertEqual([c for c in self.calls if "run server" in c], [])

    def test_web_search_that_was_not_switched_on_is_tried_again(self):
        first, second = self.up(None, times=2, refuse="run server on")
        self.assertIn("KUMONREN_WEB_SEARCH=pending", second.splitlines())
        self.assertEqual(len([c for c in self.calls if "server on" in c]), 2)

    def test_new_env_gets_code_and_package_hosts(self):
        for env in (None, ""):
            with self.subTest(env=env):
                [line] = hosts(self.up(env)[0])
                listed = line.removeprefix("SANDBOX_HOSTS=").split(",")
                self.assertIn("github.com", listed)
                self.assertIn("pypi.org", listed)

    def test_existing_env_without_the_line_stays_closed(self):
        after = self.up("KUMONREN_MODEL=own-model\n")[0]
        self.assertEqual(hosts(after), ["SANDBOX_HOSTS="])

    def test_value_of_the_user_stays(self):
        for value in ("", "git.example.com"):
            with self.subTest(value=value):
                after = self.up(f"SANDBOX_HOSTS={value}\n")[0]
                self.assertEqual(hosts(after), [f"SANDBOX_HOSTS={value}"])

    def test_second_run_changes_nothing(self):
        for env in (None, "KUMONREN_MODEL=own-model\n"):
            with self.subTest(env=env):
                first, second = self.up(env, times=2)
                self.assertEqual(first, second)

class InterruptedFirstRunTest(unittest.TestCase):
    """A first run that ends between the budgets must not leave spending open."""

    def run_twice(self, script, directory, command):
        secrets = directory / "secrets.sh"
        whole = (ROOT / "deploy/compose/secrets.sh").read_text()
        environ = {"PATH": f"{directory / 'bin'}:{os.environ['PATH']}"}
        secrets.write_text(whole + INTERRUPTED)
        first = subprocess.run(command, env=environ, capture_output=True,
                               text=True, timeout=60)
        self.assertEqual(first.returncode, 9, first.stderr)
        secrets.write_text(whole)
        again = subprocess.run(command, env=environ, capture_output=True,
                               text=True, timeout=60)
        self.assertEqual(again.returncode, 0, again.stderr)
        return budgets((script / ".env").read_text())

    def test_up(self):
        with tempfile.TemporaryDirectory() as work:
            compose = Path(work)
            shutil.copy(ROOT / "deploy/compose/up.sh", compose)
            (compose / "bin").mkdir()
            (compose / "bin/docker").write_text("#!/bin/sh\n")
            (compose / "bin/docker").chmod(0o755)
            after = self.run_twice(compose, compose, ["sh", compose / "up.sh"])
        self.assertEqual(after, ["KUMONREN_DAY_BUDGET_MICRO=20000000",
                                 "KUMONREN_BUDGET_MICRO=1000000"])

    def test_install(self):
        with tempfile.TemporaryDirectory() as work:
            home = Path(work)
            release = home / "releases/1"
            release.mkdir(parents=True)
            command = ["bash", "-euc", '. "$1"; home=$2 project=kumonren; write_settings 1',
                       "bash", ROOT / "deploy/install/manage.sh", home]
            after = self.run_twice(home, release, command)
        self.assertEqual(after, ["KUMONREN_DAY_BUDGET_MICRO=20000000",
                                 "KUMONREN_BUDGET_MICRO=20000000"])


class ManageSettingsHostsTest(unittest.TestCase):
    def install(self, env, times=1):
        """Runs write_settings of manage.sh over this .env, returns each result."""
        with tempfile.TemporaryDirectory() as work:
            home = Path(work)
            release = home / "releases/1"
            release.mkdir(parents=True)
            shutil.copy(ROOT / "deploy/compose/secrets.sh", release)
            if env is not None:
                (home / ".env").write_text(env)
            command = ["bash", "-euc", '. "$1"; home=$2 project=kumonren; write_settings 1',
                       "bash", ROOT / "deploy/install/manage.sh", home]
            files = []
            for _ in range(times):
                done = subprocess.run(command, env={"PATH": os.environ["PATH"]},
                                      capture_output=True, text=True, timeout=60)
                self.assertEqual(done.returncode, 0, done.stderr)
                files.append((home / ".env").read_text())
            return files

    def test_new_home_gets_code_and_package_hosts(self):
        [line] = hosts(self.install(None)[0])
        listed = line.removeprefix("SANDBOX_HOSTS=").split(",")
        self.assertIn("github.com", listed)
        self.assertIn("pypi.org", listed)

    def test_existing_env_without_the_line_gets_none(self):
        for after in self.install("KUMONREN_MODEL=own-model\n", times=2):
            self.assertEqual(hosts(after), [])

    def test_empty_value_of_the_user_stays(self):
        for after in self.install("SANDBOX_HOSTS=\n", times=2):
            self.assertEqual(hosts(after), ["SANDBOX_HOSTS="])


if __name__ == "__main__":
    unittest.main()
