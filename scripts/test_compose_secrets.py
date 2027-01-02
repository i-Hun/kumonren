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


def timeouts(env):
    return [line for line in env.splitlines()
            if line.startswith("KUMONREN_MODEL_TIMEOUT_SECONDS=")]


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


class OwnAddressesTest(unittest.TestCase):
    """Sandboxes may reach every public host, but not this computer."""

    def noted(self, env, cards, names=""):
        with tempfile.TemporaryDirectory() as work:
            work = Path(work)
            for name, printed in (("ip", cards), ("getent", names)):
                tool = work / name
                # getent fails for a name that nobody knows.
                tool.write_text(f"#!/bin/sh\nprintf '{printed}'\n[ -n '{printed}' ]\n")
                tool.chmod(0o755)
            (work / ".env").write_text(env)
            (work / ".env").chmod(0o600)
            path = f"{work}:{os.environ['PATH']}"
            done = subprocess.run(
                ["bash", "-euo", "pipefail", "-c", '. "$1"; note_own_addresses', "bash",
                 ROOT / "deploy/compose/secrets.sh"],
                cwd=work, env={**os.environ, "PATH": path}, capture_output=True, text=True, timeout=60)
            self.assertEqual(done.returncode, 0, done.stderr)
            self.assertEqual((work / ".env").stat().st_mode & 0o777, 0o600)
            return (work / ".env").read_text()

    def test_public_addresses_of_cards_and_of_the_own_name(self):
        cards = ("1: lo inet 127.0.0.1/8 scope host\\n2: eth0 inet 203.0.113.5/24 scope global\\n"
                 "3: docker0 inet 172.17.0.1/16 scope global\\n4: eth1 inet 192.168.1.4/24 scope global\\n")
        env = "A=1\nKUMONREN_PUBLIC_URL=https://agents.example.com:8443/x"
        noted = self.noted(env, cards, "198.51.100.7 STREAM agents.example.com\\n")
        self.assertEqual(noted, env + "\nSANDBOX_OWN_ADDRESSES=198.51.100.7/32,203.0.113.5/32\n")

    def test_old_ones_go_and_none_is_fine(self):
        noted = self.noted("SANDBOX_OWN_ADDRESSES=203.0.113.5/32\nA=1\n", "", "")
        self.assertEqual(noted, "A=1\nSANDBOX_OWN_ADDRESSES=\n")
        self.assertEqual(self.noted(noted, "", ""), noted)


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
            environ["KUMONREN_WEB_SEARCH"] = "off"
            files = []
            for _ in range(times):
                done = subprocess.run(["sh", compose / "up.sh"], env=environ,
                                      capture_output=True, text=True, timeout=60)
                self.assertEqual(done.returncode, 0, done.stderr)
                files.append((compose / ".env").read_text())
            return files

    def test_new_env_opens_every_public_host(self):
        for env in (None, ""):
            with self.subTest(env=env):
                self.assertEqual(hosts(self.up(env)[0]), ["SANDBOX_HOSTS=*"])

    def test_existing_env_without_the_line_stays_closed(self):
        after = self.up("KUMONREN_MODEL=own-model\n")[0]
        self.assertEqual(hosts(after), ["SANDBOX_HOSTS="])

    def test_value_of_the_user_stays(self):
        for value in ("", "git.example.com"):
            with self.subTest(value=value):
                after = self.up(f"SANDBOX_HOSTS={value}\n")[0]
                self.assertEqual(hosts(after), [f"SANDBOX_HOSTS={value}"])

    def test_new_env_lets_a_model_write_a_long_answer(self):
        """The time is for the whole answer, not for the silence in it."""
        self.assertEqual(timeouts(self.up(None)[0]),
                         ["KUMONREN_MODEL_TIMEOUT_SECONDS=180"])

    def test_model_timeout_of_the_user_stays(self):
        line = "KUMONREN_MODEL_TIMEOUT_SECONDS=20"
        self.assertEqual(timeouts(self.up(line + "\n")[0]), [line])

    def test_second_run_changes_nothing(self):
        for env in (None, "KUMONREN_MODEL=own-model\n"):
            with self.subTest(env=env):
                first, second = self.up(env, times=2)
                self.assertEqual(first, second)

    def test_published_hub_port_matches_the_local_url(self):
        compose = ROOT / "deploy/compose"
        defaults = self.up(None)[0]
        with tempfile.TemporaryDirectory() as work:
            env_file = Path(work) / "compose.env"
            for overlay in (None, "ha.yaml"):
                command = ["docker", "compose", "--env-file", env_file,
                           "-f", compose / "compose.yaml"]
                if overlay:
                    command += ["-f", compose / overlay]
                for setting, port in (("", "4000"), ("KUMONREN_PORT=4101\n", "4101")):
                    with self.subTest(overlay=overlay, port=port):
                        env_file.write_text(defaults + setting)
                        done = subprocess.run(
                            command + ["config", "--format", "json"],
                            env={"PATH": os.environ["PATH"]},
                            capture_output=True, text=True, timeout=15,
                        )
                        self.assertEqual(done.returncode, 0, done.stderr)
                        services = json.loads(done.stdout)["services"]
                        self.assertEqual(
                            [(p["host_ip"], p["published"], p["target"])
                             for p in services["hub"]["ports"]],
                            [("127.0.0.1", port, 4000)],
                        )
                        for hub in ("hub-a", "hub-b") if overlay else ("hub",):
                            self.assertEqual(
                                services[hub]["environment"]["KUMONREN_LOCAL_URL"],
                                f"http://localhost:{port}",
                            )

    def test_both_proxies_refuse_the_own_and_the_named_addresses(self):
        compose = ROOT / "deploy/compose"
        defaults = self.up(None)[0]
        own, refused = "198.51.100.7/32,203.0.113.5/32", "192.0.2.1/32,192.0.2.2/32"
        # No address is no range, and smokescreen takes no empty one.
        nothing = "240.0.0.0/4"
        with tempfile.TemporaryDirectory() as work:
            env_file = Path(work) / "compose.env"
            for values, expected in (((own, refused), [own, refused]),
                                     (("", ""), [nothing, nothing])):
                env_file.write_text(defaults + "\nSANDBOX_OWN_ADDRESSES=%s\n"
                                    "SANDBOX_REFUSED=%s\n" % values)
                for overlay in ([], ["-f", compose / "team.yaml"]):
                    done = subprocess.run(
                        ["docker", "compose", "--env-file", env_file,
                         "-f", compose / "compose.yaml", *overlay,
                         "config", "--format", "json"],
                        env={"PATH": os.environ["PATH"], "KUMONREN_VERSION": "0"},
                        capture_output=True, text=True, timeout=15,
                    )
                    self.assertEqual(done.returncode, 0, done.stderr)
                    services = json.loads(done.stdout)["services"]
                    for name in ("egress", "egress-private"):
                        with self.subTest(name=name, values=values, overlay=overlay):
                            command = services[name]["command"]
                            self.assertEqual(
                                [command[at + 1] for at, word in enumerate(command)
                                 if word == "--deny-range"], expected)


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
        self.assertEqual(after, ["KUMONREN_DAY_BUDGET_MICRO=1000000000",
                                 "KUMONREN_BUDGET_MICRO=1000000"])

    def test_install(self):
        with tempfile.TemporaryDirectory() as work:
            home = Path(work)
            release = home / "releases/1"
            release.mkdir(parents=True)
            command = ["bash", "-euc", '. "$1"; home=$2 project=kumonren; write_settings 1',
                       "bash", ROOT / "deploy/install/manage.sh", home]
            after = self.run_twice(home, release, command)
        self.assertEqual(after, ["KUMONREN_DAY_BUDGET_MICRO=1000000000",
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

    def test_new_home_opens_every_public_host(self):
        self.assertEqual(hosts(self.install(None)[0]), ["SANDBOX_HOSTS=*"])

    def test_existing_env_without_the_line_gets_none(self):
        for after in self.install("KUMONREN_MODEL=own-model\n", times=2):
            self.assertEqual(hosts(after), [])

    def test_an_update_notes_the_addresses_of_this_computer(self):
        # Release 0.2.0 starts the new one with a script that does not note them.
        self.assertIn("\nSANDBOX_OWN_ADDRESSES=", self.install("KUMONREN_MODEL=own-model\n")[0])

    def test_empty_value_of_the_user_stays(self):
        for after in self.install("SANDBOX_HOSTS=\n", times=2):
            self.assertEqual(hosts(after), ["SANDBOX_HOSTS="])


if __name__ == "__main__":
    import test_install_web_search

    # CI runs this script directly; include both installer suites there.
    def load_tests(loader, tests, _pattern):
        tests.addTests(loader.loadTestsFromModule(test_install_web_search))
        return tests

    unittest.main()
