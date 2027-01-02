"""Run the single-machine installers without Docker, a hub, or the network."""

from functools import wraps
import fcntl
import os
from pathlib import Path
import shutil
import subprocess
import tempfile
import time
import unittest

ROOT = Path(__file__).resolve().parents[1]
MARK = "KUMONREN_WEB_SEARCH="
WEB_UP = "up --detach --wait --no-build web-search searxng web-egress"

DOCKER = r'''#!/bin/sh
set -eu
printf '%s\n' "$*" >>"$HOME/calls"
failure=${DOCKER_TEST_FAILURE:-}
case "$*" in
  # The lock of the installation is free while images build.
  'build '*) flock -w 5 . true ;;
  'version --format '*) echo 28.0.0 ;;
  'compose version --short') echo 2.30.0 ;;
  'volume inspect '*) exit 1 ;;
  'volume ls --quiet --filter label=com.docker.compose.project=kumonren')
    [ "${DOCKER_TEST_UPDATE:-}" != 1 ] || echo kumonren_postgres ;;
  'run --rm --network none --user 0 '*'--entrypoint tar '*) tar -cf - -T /dev/null ;;
  'inspect --format '*) echo 'true false 0' ;;
  *'config --images') echo test/hub:1 ;;
  *'ps --quiet engine') echo engine ;;
  *'up --detach --wait --no-build web-search searxng web-egress') [ "$failure" != web-startup ] ;;
  *'up --'*) [ "$failure" != startup ] ;;
  *'api/v1/mcp-servers'*) echo 'unexpected catalog HTTP lookup' >&2; exit 1 ;;
  *'run server publish-if-empty local company web /dev/stdin')
    if [ "$failure" = hold-publish ]; then
      : >"$HOME/publishing"
      while [ ! -e "$HOME/release" ]; do "$REAL_SLEEP" 0.05; done
    fi
    [ "$failure" != publish ] || exit 1
    if [ -s "$HOME/server" ]; then
      echo occupied
      exit 0
    fi
    echo 'docker: publishing web' >&2
    cat >"$HOME/published"
    echo true >"$HOME/server"
    printf '%s\n' "$*" >>"$HOME/applied"
    [ "$failure" != lost-reply ] || exit 1
    echo published ;;
  *'stop web-search searxng web-egress') [ "$failure" != stop ] ;;
  *'run server publish local company web /dev/stdin') [ "$failure" != manual-publish ] ;;
  *'run server off local company web')
    [ "$failure" != off ] || exit 1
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
                    "TMPDIR": str(self.work), "KUMONREN_PORT": "54989",
                    "REAL_SLEEP": shutil.which("sleep")}
        self.command("docker", DOCKER)
        self.command("curl", CURL)
        self.command("cat", '#!/bin/sh\n[ "$*" != "/proc/net/tcp /proc/net/tcp6" ] || exit 0\n'
                     f'exec "{shutil.which("cat")}" "$@"\n')
        self.command("sleep", "#!/bin/sh\nexit 0\n")
        self.server = self.work / "server"

    def record_locks(self):
        """Every call of flock is written down before the real one runs."""
        self.command("flock", '#!/bin/sh\nprintf \'%s\\n\' "$*" >>"$HOME/locks"\n'
                     f'exec "{shutil.which("flock")}" "$@"\n')

    def directory_locks(self):
        path = self.work / "locks"
        return path.read_text().splitlines().count("-x 8") if path.exists() else 0

    def start(self, command, **env):
        return subprocess.Popen(command, cwd=self.work, env=self.env | env, stdin=subprocess.DEVNULL,
                                stdout=subprocess.PIPE, stderr=subprocess.STDOUT, text=True,
                                start_new_session=True)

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

    def web_starts(self):
        return [line for line in self.docker_calls() if line.endswith(WEB_UP)]

    def publications(self):
        return [line for line in self.docker_calls() if "run server publish-if-empty " in line]

    def mutations(self):
        applied = self.work / "applied"
        return (applied.read_text().splitlines() if applied.exists() else []) + [
            line for line in self.docker_calls()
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
        for text in ("search queries go through the local SearXNG and its proxy to external search engines",
                     "page reads go through the proxy to the requested public sites", "docker: publishing web"):
            self.assertIn(text, output)
        self.assertLess(output.index("external search engines"), output.index("docker: publishing web"), output)
        self.assertNotIn("Exa", output)
        calls = machine.docker_calls()
        self.assertEqual(len(machine.web_starts()), 1, calls)
        self.assertLess(calls.index(machine.web_starts()[0]), calls.index(machine.publications()[0]))
        self.assert_choice(machine, entry, "searxng")
        self.assertEqual(machine.server.read_text(), "true\n")
        self.assertEqual((machine.work / "published").read_text(),
                         (ROOT / "deploy/compose/web/server.json").read_text())
        calls = machine.mutations()
        self.assertEqual(len(calls), 1, calls)
        self.assert_install(machine.install(entry, KUMONREN_WEB_SEARCH="off"))
        self.assert_choice(machine, entry, "searxng")
        self.assertEqual(machine.mutations(), calls)
        self.assertEqual(len(machine.publications()), 1)
        self.assertEqual(len(machine.web_starts()), 2)

    def stop_web(self, machine):
        self.assert_install(machine.run(["docker", "compose", "stop", "web-search", "searxng", "web-egress"]))

    @both_installers
    def test_restart_resumes_stopped_search_without_touching_the_catalog(self, entry, machine):
        self.assert_install(machine.install(entry))
        # Switched off in the UI, then the services stopped.
        self.assert_install(machine.run(["docker", "compose", "exec", "-T", "hub", "/app/entrypoint.sh",
                                         "run", "server", "off", "local", "company", "web"]))
        self.stop_web(machine)
        calls = machine.mutations()
        output = self.assert_install(machine.install(entry))
        self.assertEqual(len(machine.web_starts()), 2)
        self.assertIn("MCP catalog was not changed", output)
        self.assertEqual(len(machine.publications()), 1)
        self.assertEqual(machine.mutations(), calls)
        self.assertEqual(machine.server.read_text(), "false\n")
        self.assert_choice(machine, entry, "searxng")

    @both_installers
    def test_failed_resume_is_reported_and_retried(self, entry, machine):
        self.assert_install(machine.install(entry))
        self.stop_web(machine)
        output = self.assert_install(machine.install(entry, DOCKER_TEST_FAILURE="web-startup"))
        self.assertIn("did not start", output)
        self.assertNotIn("services are running", output)
        self.assert_choice(machine, entry, "searxng")
        output = self.assert_install(machine.install(entry))
        self.assertIn("services are running", output)
        self.assertEqual(len(machine.web_starts()), 3)
        self.assertEqual(len(machine.publications()), 1)

    @both_installers
    def test_only_an_unambiguous_searxng_marker_resumes(self, entry, machine):
        for contents in (f"{MARK}searxng\nNOTE='mentions KUMONREN_WEB_SEARCH'\n", f"{MARK}searxng\n{MARK}off\n",
                         f" {MARK}searxng\n", f"NOTE=1\n{MARK}searxng\n", f"{MARK}kept\n"):
            with self.subTest(contents=contents), tempfile.TemporaryDirectory(dir=machine.work) as work:
                attempt = Machine(work)
                settings = attempt.settings(entry)
                settings.parent.mkdir(exist_ok=True)
                settings.write_text(contents)
                self.assert_install(attempt.install(entry))
                self.assertEqual(attempt.web_starts(), [])
                self.assertEqual(attempt.publications(), [])
                self.assertTrue(settings.read_text().startswith(contents))

    def web(self, machine, verb, **env):
        return machine.run(["sh", machine.compose / "web.sh", verb], **env)

    def test_manual_off_after_setup_persists_across_restarts(self):
        with tempfile.TemporaryDirectory(dir=ROOT) as work:
            machine = Machine(work)
            self.assert_install(machine.install("compose"))
            self.assert_install(self.web(machine, "off"))
            self.assert_choice(machine, "compose", "off")
            self.assertEqual(machine.server.read_text(), "false\n")
            self.assertTrue(any(line.endswith("stop web-search searxng web-egress") for line in machine.docker_calls()))
            self.assert_install(machine.install("compose"))
            self.assertEqual(len(machine.web_starts()), 1)
            self.assertEqual(machine.server.read_text(), "false\n")

    def test_manual_switches_change_only_an_unambiguous_managed_marker(self):
        ambiguous = f"{MARK}searxng\nNOTE=KUMONREN_WEB_SEARCH\n"
        cases = (("off", "pending", "off"), ("off", "searxng", "off"), ("off", "kept", "off"),
                 ("on", "off", "searxng"), ("on", "kept", "searxng"), ("on", "pending", "searxng"),
                 ("off", None, None), ("on", None, None))
        cases = [(verb, "NOTE=1\n" if old is None else f"{MARK}{old}\n",
                  "NOTE=1\n" if new is None else f"{MARK}{new}\n") for verb, old, new in cases]
        cases += [(verb, ambiguous, ambiguous) for verb in ("off", "on")]
        for verb, before, after in cases:
            with self.subTest(verb=verb, before=before), tempfile.TemporaryDirectory(dir=ROOT) as work:
                machine = Machine(work)
                machine.server.write_text("true\n")
                settings = machine.settings("compose")
                settings.write_text(before)
                self.assert_install(self.web(machine, verb))
                self.assertTrue(settings.read_text().startswith(after), settings.read_text())
                self.assertEqual(settings.read_text().count("KUMONREN_WEB_SEARCH"),
                                 after.count("KUMONREN_WEB_SEARCH"))

    def test_failed_manual_on_keeps_off(self):
        with tempfile.TemporaryDirectory(dir=ROOT) as work:
            machine = Machine(work)
            machine.settings("compose").write_text(MARK + "off\n")
            self.assertNotEqual(self.web(machine, "on", DOCKER_TEST_FAILURE="startup").returncode, 0)
            self.assert_choice(machine, "compose", "off")

    def wait_until(self, condition, process):
        end = time.monotonic() + 20
        while not condition():
            if process.poll() is not None or time.monotonic() > end:
                return
            time.sleep(0.02)

    def finish(self, process):
        output = process.communicate(timeout=20)[0]
        return process.returncode, output

    def pause_at(self, machine, tool, condition):
        """The first matching call of tool waits until the file `release` is there."""
        machine.command(tool, f'''#!/bin/sh
if {condition} && [ ! -e "$HOME/paused" ]; then
  : >"$HOME/paused"
  while [ ! -e "$HOME/release" ]; do "$REAL_SLEEP" 0.05; done
fi
exec "{shutil.which(tool)}" "$@"
''')

    def test_manual_off_during_the_rewrite_of_reports_is_not_lost(self):
        with tempfile.TemporaryDirectory(dir=ROOT) as work:
            machine = Machine(work)
            self.assert_install(machine.install("compose", KUMONREN_MODEL="custom"))
            self.assert_choice(machine, "compose", "searxng")
            machine.record_locks()
            self.pause_at(machine, "mv", '[ "$*" = ".env.tmp .env" ]')
            installer = machine.start(["sh", machine.compose / "up.sh"])
            off = None
            try:
                self.wait_until((machine.work / "paused").exists, installer)
                self.assertTrue((machine.work / "paused").exists())
                locks = machine.directory_locks()
                off = machine.start(["sh", machine.compose / "web.sh", "off"])
                self.wait_until(lambda: machine.directory_locks() > locks, off)
                time.sleep(0.3)
                self.assertIsNone(off.poll(), "web.sh off ran in the middle of the rewrite of .env")
            finally:
                (machine.work / "release").touch()
                results = [self.finish(process) for process in (installer, off) if process]
            for code, output in results:
                self.assertEqual(code, 0, output)
            self.assert_choice(machine, "compose", "off")
            self.assertEqual(machine.server.read_text(), "false\n")
            calls = machine.docker_calls()
            stop = next(i for i, line in enumerate(calls) if line.endswith("stop web-search searxng web-egress"))
            self.assertFalse(any(line.endswith(WEB_UP) for line in calls[stop:]), calls)

    @both_installers
    def test_lock_is_held_from_the_choice_through_the_other_settings(self, entry, machine):
        self.pause_at(machine, "od", "true")
        command = (["sh", machine.compose / "up.sh"] if entry == "compose"
                   else ["bash", machine.bundle / "kumonren", "install"])
        installer = machine.start(command)
        held = None
        try:
            self.wait_until((machine.work / "paused").exists, installer)
            self.assertTrue((machine.work / "paused").exists())
            held = os.open(machine.settings(entry).parent, os.O_RDONLY)
            with self.assertRaises(BlockingIOError):
                fcntl.flock(held, fcntl.LOCK_EX | fcntl.LOCK_NB)
        finally:
            if held is not None:
                os.close(held)
            (machine.work / "release").touch()
            code, output = self.finish(installer)
        self.assertEqual(code, 0, output)

    def test_manual_off_during_installer_publication_waits_and_wins(self):
        with tempfile.TemporaryDirectory(dir=ROOT) as work:
            machine = Machine(work)
            machine.record_locks()
            installer = machine.start(["sh", machine.compose / "up.sh"], DOCKER_TEST_FAILURE="hold-publish")
            off = None
            try:
                self.wait_until((machine.work / "publishing").exists, installer)
                self.assertTrue((machine.work / "publishing").exists())
                locks = machine.directory_locks()
                off = machine.start(["sh", machine.compose / "web.sh", "off"])
                self.wait_until(lambda: machine.directory_locks() > locks, off)
                time.sleep(0.3)
                self.assertIsNone(off.poll(), "web.sh off ran in the middle of the installer")
                self.assert_choice(machine, "compose", "pending")
            finally:
                (machine.work / "release").touch()
                results = [self.finish(process) for process in (installer, off) if process]
            for code, output in results:
                self.assertEqual(code, 0, output)
            self.assert_choice(machine, "compose", "off")
            self.assertEqual(machine.server.read_text(), "false\n")
            self.assertTrue(machine.docker_calls()[-1].endswith("stop web-search searxng web-egress"))

    @both_installers
    def test_installer_choice_waits_for_the_lock_of_the_install_directory(self, entry, machine):
        machine.record_locks()
        directory = machine.settings(entry).parent
        directory.mkdir(exist_ok=True)
        command = (["sh", machine.compose / "up.sh"] if entry == "compose"
                   else ["bash", machine.bundle / "kumonren", "install"])
        held = os.open(directory, os.O_RDONLY)
        installer = None
        try:
            fcntl.flock(held, fcntl.LOCK_EX)
            installer = machine.start(command)
            self.wait_until(lambda: machine.directory_locks() > 0, installer)
            time.sleep(0.3)
            self.assertIsNone(installer.poll())
            self.assertFalse(machine.settings(entry).exists())
        finally:
            os.close(held)
            if installer:
                code, output = self.finish(installer)
        self.assertEqual(code, 0, output)
        self.assert_choice(machine, entry, "searxng")

    def test_failed_manual_off_persists_the_choice_and_still_stops(self):
        for failure in ("off", "missing", "stop"):
            with self.subTest(failure), tempfile.TemporaryDirectory(dir=ROOT) as work:
                machine = Machine(work)
                machine.settings("compose").write_text(MARK + "searxng\n")
                if failure != "missing":
                    machine.server.write_text("true\n")
                result = self.web(machine, "off", DOCKER_TEST_FAILURE=failure)
                self.assertNotEqual(result.returncode, 0, result.stdout)
                self.assertIn("web.sh: could not", result.stdout)
                self.assert_choice(machine, "compose", "off")
                self.assertTrue(any(line.endswith("stop web-search searxng web-egress")
                                    for line in machine.docker_calls()), machine.docker_calls())

    def test_failed_manual_publication_does_not_enable_or_mark(self):
        with tempfile.TemporaryDirectory(dir=ROOT) as work:
            machine = Machine(work)
            machine.settings("compose").write_text(MARK + "off\n")
            self.assertNotEqual(self.web(machine, "on", DOCKER_TEST_FAILURE="manual-publish").returncode, 0)
            self.assert_choice(machine, "compose", "off")
            self.assertFalse(any("run server on " in line for line in machine.docker_calls()))

    def backup(self, work, env_text, operator=None):
        """Runs the real copy_settings and start_database of the Compose backup."""
        work = Path(work)
        (work / "old.env").write_text(env_text)
        if operator is not None:
            (work / "new.env").write_text(operator)
        script = '''set -euo pipefail
here=$1/deploy/backup
export COMPOSE_ENV_FILES=$2/old.env
. "$here/compose.sh"
copy_settings "$2"
env_file=$2/new.env
compose() { :; }
builds_images() { return 1; }
start_database "$2"
start_database "$2"'''
        done = subprocess.run(["bash", "-c", script, "bash", ROOT, work], capture_output=True,
                              text=True, timeout=20)
        self.assertEqual(done.returncode, 0, done.stderr)
        return (work / "config.env").read_text(), (work / "new.env").read_text()

    def test_backup_and_restore_keep_a_valid_installer_choice_first(self):
        for choice in ("pending", "kept", "off", "searxng"):
            for operator in (None, "KUMONREN_MCP_SECRET=kept"):
                with self.subTest(choice=choice, operator=operator), tempfile.TemporaryDirectory() as work:
                    config, restored = self.backup(
                        work, f"{MARK}{choice}\nKUMONREN_PORT=4001\nKUMONREN_TOKEN=private\n", operator)
                    for text in (config, restored):
                        self.assertEqual(text.splitlines()[0], MARK + choice)
                        self.assertEqual(text.count("KUMONREN_WEB_SEARCH"), 1, text)
                        self.assertNotIn("private", text)
                    self.assertIn("KUMONREN_PORT=4001", restored)
                    if operator:
                        self.assertIn(operator + "\n", restored)

    def test_backup_and_restore_do_not_enroll_other_installations(self):
        first = MARK + "searxng\n"
        for contents in ("KUMONREN_PORT=1\n", f"KUMONREN_PORT=1\n{first}", f" {first}", MARK + "exa\n",
                         first + first, first + "NOTE='before\nKUMONREN_WEB_SEARCH\nafter'\n",
                         f"NOTE='before\n{first}after'\n", first + "KUMONREN_TEAM_SETUP=\n"):
            with self.subTest(contents=contents), tempfile.TemporaryDirectory() as work:
                config, restored = self.backup(work, contents)
                for text in (config, restored):
                    self.assertNotIn("KUMONREN_WEB_SEARCH", text)

    def test_restore_leaves_a_choice_of_the_operator_alone(self):
        with tempfile.TemporaryDirectory() as work:
            _, restored = self.backup(work, MARK + "searxng\n", MARK + "off\n")
            self.assertEqual(restored.splitlines()[0], MARK + "off")
            self.assertEqual(restored.count("KUMONREN_WEB_SEARCH"), 1)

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
        self.assert_choice(machine, entry, "searxng")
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
            self.assertEqual(machine.web_starts(), [])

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
        self.assertEqual(len(machine.publications()), 1)
        self.assertIn("may already be configured", output)
        self.assertNotIn("web search configured", output)
        self.assert_install(machine.install(entry))
        self.assert_choice(machine, entry, "searxng")
        self.assertEqual(len(machine.publications()), 2)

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
        self.assertEqual(len(machine.publications()), 2)

    @both_installers
    def test_completion_failure_preserves_pending_without_false_success_or_unsafe_retry(self, entry, machine):
        for tool in ("mv", "sed"):
            with self.subTest(tool=tool), tempfile.TemporaryDirectory(dir=machine.work) as work:
                attempt = Machine(work)
                attempt.refuse_marker_write(tool, "searxng")
                output = self.assert_install(attempt.install(entry))
                self.assert_choice(attempt, entry, "pending")
                self.assertEqual(attempt.server.read_text(), "true\n")
                self.assertIn("could not record", output)
                self.assertNotIn("web search configured", output)
                self.assertNotIn("is not on", output)
                calls = attempt.mutations()
                (attempt.bin / tool).unlink()
                self.assert_install(attempt.install(entry))
                self.assert_choice(attempt, entry, "kept")
                self.assertEqual(attempt.mutations(), calls)
                self.assertEqual(len(attempt.publications()), 2)

    @both_installers
    def test_disabled_catalog_entry_is_left_unchanged(self, entry, machine):
        machine.server.write_text("false\n")
        output = self.assert_install(machine.install(entry))
        self.assert_choice(machine, entry, "kept")
        self.assertEqual(machine.server.read_text(), "false\n")
        self.assertEqual(machine.mutations(), [])
        self.assertEqual(len(machine.publications()), 1)
        self.assertIn("existing MCP configuration left unchanged", output)
        self.assertNotIn("web search configured", output)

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

    @both_installers
    def test_ambiguous_env_does_not_authorize_setup_or_get_rewritten(self, entry, machine):
        multiline = f"KUMONREN_UNRELATED='before\n{MARK}pending\nafter'\n"
        later = (multiline, f" {MARK}off\n", f"\u00a0{MARK}off\n", "NOTE='mentions KUMONREN_WEB_SEARCH'\n")
        for contents in (multiline, *(f"{MARK}pending\n{line}" for line in later)):
            for option in ("off", ""):
                with self.subTest(contents=contents, option=option), tempfile.TemporaryDirectory(dir=machine.work) as work:
                    attempt = Machine(work)
                    settings = attempt.settings(entry)
                    settings.parent.mkdir(exist_ok=True)
                    settings.write_text(contents)
                    self.assert_install(attempt.install(entry, KUMONREN_WEB_SEARCH=option))
                    self.assertEqual(attempt.publications(), [])
                    self.assertTrue(settings.read_text().startswith(contents))

    def test_update_and_status_do_not_consume_pending_installer_setup(self):
        with tempfile.TemporaryDirectory(dir=ROOT) as work:
            machine = Machine(work)
            self.assert_install(machine.install("release", DOCKER_TEST_FAILURE="publish"))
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
            self.assertEqual(len(machine.publications()), 1)
            self.assertEqual(len(machine.web_starts()), 1)
            self.assertEqual(machine.mutations(), [])

    @both_installers
    def test_web_start_failure_publishes_nothing_and_retries(self, entry, machine):
        output = self.assert_install(machine.install(entry, DOCKER_TEST_FAILURE="web-startup"))
        self.assertIn("did not start", output)
        self.assertNotIn("web search configured", output)
        self.assert_choice(machine, entry, "pending")
        self.assertEqual(machine.publications(), [])
        self.assert_install(machine.install(entry))
        self.assert_choice(machine, entry, "searxng")
        self.assertEqual(len(machine.web_starts()), 2)

    def test_nothing_is_activated_when_the_disclosure_cannot_be_written(self):
        with tempfile.TemporaryDirectory(dir=ROOT) as work:
            machine = Machine(work)
            (machine.compose / ".env").write_text(MARK + "pending\n")
            result = machine.run(["sh", "-c", 'cd compose && . ./secrets.sh && '
                                  'configure_web_search web/server.json docker compose 2>&-'])
            self.assertNotEqual(result.returncode, 0, result.stdout)
            self.assertEqual(machine.docker_calls(), [])
            self.assert_choice(machine, "compose", "pending")

    def test_uninstall_removes_the_web_services_too(self):
        with tempfile.TemporaryDirectory(dir=ROOT) as work:
            machine = Machine(work)
            self.assert_install(machine.install("release"))
            self.assert_install(machine.run(["bash", machine.bundle / "kumonren", "uninstall"]))
            self.assertTrue(any(line.endswith("--profile web down") for line in machine.docker_calls()),
                            machine.docker_calls())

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
