"""Run the single-machine installers without Docker, a hub, or the network."""

from functools import wraps
import os
from pathlib import Path
import shutil
import subprocess
import tempfile
import unittest


ROOT = Path(__file__).resolve().parents[1]
MARK = "KUMONREN_WEB_SEARCH="

DOCKER = r'''#!/bin/sh
set -eu
printf '%s\n' "$*" >>"$HOME/calls"
failure=${DOCKER_TEST_FAILURE:-}
case "$*" in
  'version --format '*) echo 28.0.0 ;;
  'compose version --short') echo 2.30.0 ;;
  'volume inspect '*) exit 1 ;;
  'volume ls --quiet --filter label=com.docker.compose.project=kumonren')
    [ "${DOCKER_TEST_UPDATE:-}" != 1 ] || echo kumonren_postgres ;;
  'run --rm --network none --user 0 '*'--entrypoint tar '*) tar -cf - -T /dev/null ;;
  'inspect --format '*) echo 'true false 0' ;;
  *'config --images') echo test/hub:1 ;;
  *'ps --quiet engine') echo engine ;;
  *'up --'*) [ "$failure" != startup ] ;;
  *'api/v1/mcp-servers'*)
    [ "$failure" != unreadable ] || exit 1
    if [ -s "$HOME/server" ]; then
      state=$(cat "$HOME/server")
      printf '{"configured":true,"autonomy":"full","teams":[],"servers":[{"name":"web","on":%s,"teams":null,"text":null,"key_header":null}]}\n' "$state"
    else
      printf '{"configured":true,"autonomy":"full","teams":[],"servers":[]}\n'
    fi ;;
  *'run server list'*)
    if [ -s "$HOME/server" ] && [ "$(cat "$HOME/server")" = true ]; then
      echo 'web  https://mcp.exa.ai/mcp'
    fi ;;
  *'run server publish local company web /dev/stdin')
    echo 'docker: publishing web' >&2
    cat >"$HOME/attempted"
    [ "$failure" != publish ] || exit 1
    cp "$HOME/attempted" "$HOME/published"
    # A new hub catalog entry is on by default. Publishing preserves an old switch.
    [ -s "$HOME/server" ] || echo true >"$HOME/server"
    [ "$failure" != lost-reply ] ;;
  *'run server on local company web')
    echo 'docker: switching web on' >&2
    [ "$failure" != switch ] || exit 1
    echo true >"$HOME/server" ;;
  *'run server off local company web')
    [ -s "$HOME/server" ] || exit 1
    echo false >"$HOME/server" ;;
esac
'''

CURL = r'''#!/bin/sh
set -eu
case "$*" in
  *127.0.0.1*/healthz) exit 0 ;;
  *'/download/v1/'*|*'/download/v2/'*) cp "$HOME/assets/${4##*/}" "$3" ;;
  *) printf 'unexpected curl: %s\n' "$*" >&2; exit 1 ;;
esac
'''


class Machine:
    def __init__(self, work):
        self.work = Path(work)
        self.compose = self.work / "compose"
        self.bundle = self.work / "bundle"
        self.home = self.work / ".kumonren"
        self.bin = self.work / "bin"
        self.compose.mkdir()
        self.bundle.mkdir()
        self.bin.mkdir()
        for name in ("up.sh", "secrets.sh", "web.sh", "web"):
            source = ROOT / "deploy/compose" / name
            target = self.compose / name
            if source.is_dir():
                shutil.copytree(source, target)
            else:
                shutil.copyfile(source, target)
        for name in ("kumonren", "manage.sh", "update.sh", "plan.sh", "team.sh", "release.yaml"):
            shutil.copyfile(ROOT / "deploy/install" / name, self.bundle / name)
        shutil.copyfile(self.compose / "secrets.sh", self.bundle / "secrets.sh")
        shutil.copytree(self.compose / "web", self.bundle / "web")
        (self.bundle / "openshell").mkdir()
        shutil.copyfile(ROOT / "deploy/compose/openshell/gateway.toml", self.bundle / "openshell/gateway.toml")
        (self.bundle / "version").write_text("1\n")
        self.env = {"HOME": str(self.work), "PATH": f"{self.bin}:{os.environ['PATH']}",
                    "TMPDIR": str(self.work), "KUMONREN_PORT": "54989"}
        self.command("docker", DOCKER)
        self.command("curl", CURL)
        self.command("cat", '#!/bin/sh\n[ "$*" != "/proc/net/tcp /proc/net/tcp6" ] || exit 0\n'
                     f'exec "{shutil.which("cat")}" "$@"\n')
        self.command("sleep", "#!/bin/sh\nexit 0\n")
        self.server = self.work / "server"

    def command(self, name, text):
        tool = self.bin / name
        tool.write_text(text)
        tool.chmod(0o755)

    def install(self, entry, **env):
        if entry == "compose":
            command = ["sh", self.compose / "up.sh"]
        elif entry == "bootstrap":
            command = ["sh", "-c", 'cat "$1" | sh -s -- --version 1',
                       "sh", ROOT / "deploy/install/install.sh"]
        else:
            command = ["bash", self.bundle / "kumonren", "install"]
        return self.run(command, **env)

    def run(self, command, **env):
        return subprocess.run(command, cwd=self.work, env=self.env | env, stdin=subprocess.DEVNULL,
                              stdout=subprocess.PIPE, stderr=subprocess.STDOUT, text=True,
                              start_new_session=True, timeout=10)

    def settings(self, entry):
        return (self.compose if entry == "compose" else self.home) / ".env"

    def docker_calls(self):
        path = self.work / "calls"
        return path.read_text().splitlines() if path.exists() else []

    def starts(self):
        return [line for line in self.docker_calls() if " up --" in line]

    def mutations(self):
        return [line for line in self.docker_calls()
                if any(f"run server {verb} " in line for verb in ("publish", "on", "off"))]

    def refuse_marker_write(self, tool, choice):
        real = shutil.which(tool)
        if tool == "mv":
            body = f'''remaining=$#
for file do
  remaining=$((remaining - 1))
  [ "$remaining" -gt 0 ] || break
  if [ -f "$file" ] && grep -qx '{MARK}{choice}' "$file"; then exit 1; fi
done'''
        else:
            body = f'''case "$*" in *KUMONREN_WEB_SEARCH*{choice}*) exit 1 ;; esac'''
        self.command(tool, f'#!/bin/sh\n{body}\nexec "{real}" "$@"\n')


def both_installers(test):
    @wraps(test)
    def run(self):
        for entry in ("compose", "release"):
            with self.subTest(entry=entry), tempfile.TemporaryDirectory(dir=ROOT) as work:
                test(self, entry, Machine(work))
    return run


class InstallWebSearchTest(unittest.TestCase):
    def assert_install(self, result):
        self.assertEqual(result.returncode, 0, result.stdout)
        return result.stdout

    def assert_choice(self, machine, entry, choice):
        settings = machine.settings(entry).read_text().splitlines()
        expected = [] if choice is None else [MARK + choice]
        self.assertEqual([line for line in settings if line.startswith(MARK)], expected)

    def assert_fresh_defaults(self, machine, entry):
        settings = dict(line.split("=", 1) for line in machine.settings(entry).read_text().splitlines())
        self.assertEqual(settings.get("KUMONREN_DAY_BUDGET_MICRO"), "1000000000")
        self.assertEqual(settings.get("KUMONREN_BUDGET_MICRO"), "1000000000000")
        self.assertIn("github.com", settings.get("SANDBOX_HOSTS", "").split(","))
        self.assertIn("pypi.org", settings.get("SANDBOX_HOSTS", "").split(","))

    @both_installers
    def test_fresh_default_discloses_data_before_publish_and_configures_only_once(self, entry, machine):
        settings = machine.settings(entry)
        settings.parent.mkdir(exist_ok=True)
        settings.touch()
        output = self.assert_install(machine.install(entry))
        self.assert_fresh_defaults(machine, entry)
        for text in ("search queries", "requested page URLs", "sent to Exa", "docker: publishing web"):
            self.assertIn(text, output)
        self.assertLess(output.index("sent to Exa"), output.index("docker: publishing web"), output)
        self.assert_choice(machine, entry, "exa")
        self.assertEqual(machine.server.read_text(), "true\n")
        self.assertIn("https://mcp.exa.ai/mcp", (machine.work / "published").read_text())
        calls = machine.mutations()
        self.assertEqual(len(calls), 1, calls)
        self.assert_install(machine.install(entry, KUMONREN_WEB_SEARCH="off"))
        self.assert_choice(machine, entry, "exa")
        self.assertEqual(machine.mutations(), calls)

    def interrupt_after_marker(self, entry, machine, choice, **env):
        machine.command("touch", "#!/bin/sh\nexit 1\n")
        interrupted = machine.install(entry, **env)
        self.assertNotEqual(interrupted.returncode, 0, interrupted.stdout)
        self.assertTrue(machine.settings(entry).exists(), "marker was not saved before secrets")
        self.assertEqual(machine.settings(entry).read_text(), MARK + choice + "\n")
        (machine.bin / "touch").unlink()

    @both_installers
    def test_first_off_survives_interruption_before_secret_settings_and_retry(self, entry, machine):
        self.interrupt_after_marker(entry, machine, "off", KUMONREN_WEB_SEARCH="off")
        self.assert_install(machine.install(entry))
        self.assert_fresh_defaults(machine, entry)
        self.assert_choice(machine, entry, "off")
        self.assertEqual(machine.mutations(), [])

    @both_installers
    def test_pending_marker_only_retry_gets_fresh_defaults_without_recreating_marker(self, entry, machine):
        self.interrupt_after_marker(entry, machine, "pending")
        machine.refuse_marker_write("mv", "pending")
        self.assert_install(machine.install(entry))
        self.assert_fresh_defaults(machine, entry)
        self.assert_choice(machine, entry, "exa")
        self.assertEqual(machine.server.read_text(), "true\n")

    @both_installers
    def test_preseeded_off_survives_first_start_and_retry(self, entry, machine):
        settings = machine.settings(entry)
        settings.parent.mkdir(exist_ok=True)
        settings.write_text(MARK + "off\n")
        for starts in (1, 2):
            self.assert_install(machine.install(entry))
            self.assertEqual(len(machine.starts()), starts)
            self.assert_fresh_defaults(machine, entry)
            self.assert_choice(machine, entry, "off")
            self.assertEqual(machine.mutations(), [])

    @both_installers
    def test_off_with_other_settings_does_not_get_fresh_defaults(self, entry, machine):
        settings = machine.settings(entry)
        settings.parent.mkdir(exist_ok=True)
        settings.write_text(MARK + "off\nSANDBOX_HOSTS=git.example.com\n")
        self.assert_install(machine.install(entry))
        lines = settings.read_text().splitlines()
        self.assertNotIn("KUMONREN_BUDGET_MICRO=1000000000000", lines)
        self.assertFalse(any(line.startswith("KUMONREN_DAY_BUDGET_MICRO=") for line in lines))
        self.assertEqual([line for line in lines if line.startswith("SANDBOX_HOSTS=")],
                         ["SANDBOX_HOSTS=git.example.com"])
        self.assert_choice(machine, entry, "off")
        self.assertEqual(machine.mutations(), [])

    @both_installers
    def test_fresh_off_aborts_when_atomic_preference_write_fails(self, entry, machine):
        machine.refuse_marker_write("mv", "off")

        result = machine.install(entry, KUMONREN_WEB_SEARCH="off")

        self.assertNotEqual(result.returncode, 0, result.stdout)
        self.assertIn("could not record", result.stdout)
        settings = machine.settings(entry)
        if settings.exists():
            self.assert_choice(machine, entry, None)
        self.assertEqual(machine.starts(), [])
        self.assertEqual(machine.mutations(), [])

    def test_bootstrap_forwards_off_from_the_shell_running_the_pipe(self):
        with tempfile.TemporaryDirectory(dir=ROOT) as work:
            machine = Machine(work)
            self.assert_install(machine.run(["sh", ROOT / "deploy/install/bundle.sh", "1", machine.work / "assets"]))
            self.assert_install(machine.install("bootstrap", KUMONREN_WEB_SEARCH="off"))
            self.assert_choice(machine, "release", "off")
            self.assertEqual(machine.mutations(), [])

    @both_installers
    def test_existing_unmarked_install_is_not_enrolled(self, entry, machine):
        settings = machine.settings(entry)
        settings.parent.mkdir(exist_ok=True)
        settings.write_text("KUMONREN_MODEL=own-model\n")
        for option in ("", "off"):
            self.assert_install(machine.install(entry, KUMONREN_WEB_SEARCH=option))
            self.assert_choice(machine, entry, None)
            self.assertEqual(machine.mutations(), [])

    @both_installers
    def test_explicit_off_on_pending_retry_remains_off_without_the_variable(self, entry, machine):
        result = machine.install(entry, DOCKER_TEST_FAILURE="startup")
        self.assertNotEqual(result.returncode, 0, result.stdout)
        self.assert_choice(machine, entry, "pending")
        self.assert_install(machine.install(entry, KUMONREN_WEB_SEARCH="off"))
        self.assert_install(machine.install(entry))
        self.assert_choice(machine, entry, "off")
        self.assertEqual(machine.mutations(), [])

    @both_installers
    def test_publish_failure_is_not_success_and_can_retry_when_catalog_is_empty(self, entry, machine):
        output = self.assert_install(machine.install(entry, DOCKER_TEST_FAILURE="publish"))
        self.assert_choice(machine, entry, "pending")
        self.assertFalse(machine.server.exists())
        self.assertEqual(len(machine.mutations()), 1)
        self.assertIn("no company MCP servers", output)
        self.assertNotIn("Exa configured", output)
        self.assert_install(machine.install(entry))
        self.assert_choice(machine, entry, "exa")
        self.assertEqual(len([call for call in machine.mutations() if "server publish" in call]), 2)

    @both_installers
    def test_lost_publish_reply_does_not_republish_or_reenable_after_a_manual_switch(self, entry, machine):
        output = self.assert_install(machine.install(entry, DOCKER_TEST_FAILURE="lost-reply"))
        self.assert_choice(machine, entry, "pending")
        self.assertIn("may already be configured", output)
        self.assertNotIn("is not on", output)
        self.assertEqual(machine.server.read_text(), "true\n")
        # The CLI and the Connections switch both change this same catalog flag.
        self.assert_install(machine.run(["docker", "compose", "exec", "-T", "hub", "/app/entrypoint.sh",
                                         "run", "server", "off", "local", "company", "web"]))
        calls = machine.mutations()
        self.assert_install(machine.install(entry))
        self.assert_install(machine.install(entry))
        self.assertEqual(machine.server.read_text(), "false\n")
        self.assertEqual(machine.mutations(), calls)

    @both_installers
    def test_completion_failure_preserves_pending_without_false_success_or_unsafe_retry(self, entry, machine):
        for tool in ("mv", "sed"):
            with self.subTest(tool=tool), tempfile.TemporaryDirectory(dir=machine.work) as work:
                attempt = Machine(work)
                attempt.refuse_marker_write(tool, "exa")
                output = self.assert_install(attempt.install(entry))
                self.assert_choice(attempt, entry, "pending")
                self.assertEqual(attempt.server.read_text(), "true\n")
                self.assertIn("could not record", output)
                self.assertNotIn("Exa configured", output)
                self.assertNotIn("is not on", output)
                calls = attempt.mutations()
                (attempt.bin / tool).unlink()
                self.assert_install(attempt.install(entry))
                self.assertEqual(attempt.mutations(), calls)

    @both_installers
    def test_unknown_catalog_does_not_permit_a_mutation(self, entry, machine):
        output = self.assert_install(machine.install(entry, DOCKER_TEST_FAILURE="unreadable"))
        self.assert_choice(machine, entry, "pending")
        self.assertEqual(machine.mutations(), [])
        self.assertIn("could not read", output)

    def test_manual_compose_off_cancels_pending_auto_setup(self):
        with tempfile.TemporaryDirectory(dir=ROOT) as work:
            machine = Machine(work)
            self.assertNotEqual(machine.install("compose", DOCKER_TEST_FAILURE="startup").returncode, 0)
            machine.server.write_text("true\n")
            self.assert_install(machine.run(["sh", machine.compose / "web.sh", "off"]))
            self.assert_choice(machine, "compose", "off")
            self.assert_install(machine.install("compose"))
            self.assertEqual(machine.server.read_text(), "false\n")
            self.assertEqual(len(machine.mutations()), 1)

    def test_manual_compose_exa_discloses_data_and_respects_the_automatic_opt_out(self):
        with tempfile.TemporaryDirectory(dir=ROOT) as work:
            machine = Machine(work)
            self.assert_install(machine.install("compose", KUMONREN_WEB_SEARCH="off"))
            output = self.assert_install(machine.run(["sh", machine.compose / "web.sh", "exa"]))
            disclosure, publish = "search queries and requested page URLs are sent to Exa", "docker: publishing web"
            self.assertIn(disclosure, output)
            self.assertIn(publish, output)
            self.assertLess(output.index(disclosure), output.index(publish), output)
            calls = machine.mutations()
            self.assertEqual(machine.server.read_text(), "true\n")
            self.assert_install(machine.install("compose"))
            self.assert_choice(machine, "compose", "off")
            self.assertEqual(machine.mutations(), calls)

    def test_update_and_status_do_not_consume_pending_installer_setup(self):
        with tempfile.TemporaryDirectory(dir=ROOT) as work:
            machine = Machine(work)
            self.assert_install(machine.install("release", DOCKER_TEST_FAILURE="unreadable"))
            self.assert_choice(machine, "release", "pending")
            self.assert_install(machine.run(["sh", ROOT / "deploy/install/bundle.sh", "2", machine.work / "assets"]))
            # Do not sync unrelated files on the host; the data and commands here are local doubles.
            machine.command("sync", "#!/bin/sh\nexit 0\n")
            output = self.assert_install(machine.run(["bash", machine.bundle / "kumonren", "update", "--version", "2"],
                                                     DOCKER_TEST_UPDATE="1", KUMONREN_WEB_SEARCH="off"))
            self.assertIn("Kumonren is updated to 2.", output)
            status = self.assert_install(machine.run(["bash", machine.bundle / "kumonren", "status"]))
            self.assertIn("version:  2", status)
            self.assert_choice(machine, "release", "pending")
            self.assertEqual(machine.mutations(), [])

    def test_new_installer_can_restart_an_unmarked_old_release_without_the_helper(self):
        with tempfile.TemporaryDirectory(dir=ROOT) as work:
            machine = Machine(work)
            old = machine.home / "releases/0"
            shutil.copytree(machine.bundle, old)
            # This represents a prior bundle with settings but none of the web helpers.
            (old / "secrets.sh").write_text("add_secrets() { :; }\nadd() { :; }\nsecret() { :; }\n")
            machine.settings("release").write_text("COMPOSE_PROJECT_NAME=kumonren\nKUMONREN_VERSION=0\n"
                                                      "KUMONREN_PORT=54989\nKUMONREN_TOKEN=test\n")
            output = self.assert_install(machine.install("release", KUMONREN_WEB_SEARCH="off"))
            self.assertIn("stays so", output)
            self.assertNotIn("command not found", output)
            self.assert_choice(machine, "release", None)
            self.assertEqual(machine.mutations(), [])


if __name__ == "__main__":
    unittest.main()
