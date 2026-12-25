"""How each agent gets an empty sandbox and one task, and what it is allowed to spend."""

import base64
import json
import os
import secrets
import shlex
import subprocess
import time
import urllib.error
import urllib.request
from contextlib import suppress
from pathlib import Path

import stack
from meter import UPSTREAM_SECONDS
from stack import HERE, IMAGE, NETWORK, docker

# The files in the configuration directory of oh-my-pi, and its command line;
# "{prompt}" is replaced by the task.
OMP_MODELS = {
    "models.yml": """
providers:
  deepseek:
    baseUrl: http://meter-omp:8080/v1
    apiKey: the-meter-has-the-key
    modelOverrides:
      deepseek-flash:
        contextWindow: 200000
        maxTokens: 16384
""",
    "config.yml": "update:\n  auto: false\n",
}
# Its own prompt and all of its tools stay. Off is only what needs a network or
# the files of a person. Thinking "high" is what the API does without the field,
# and Kumonren sends none.
OMP_COMMAND = [
    "omp", "--print", "--mode", "json", "--offline", "--model", "deepseek/deepseek-flash", "--thinking", "high",
    "--auto-approve", "--no-session", "--no-title", "--no-skills", "--no-extensions", "--no-rules", "{prompt}",
]

# The limits of one task, the same for both agents.
TASK_REQUESTS = 60
TASK_MICRO = 150000
TASK_SECONDS = 900
CHECK_SECONDS = 590  # a command of the launcher may last 600

TASK_FILES = "/tmp/compare-task"  # outside of the directory of the task
WORK = "/sandbox/work"
PIECE = 60000  # characters of base64 in one command of at most 100000 bytes


def http(method, url, body=None, headers=None, seconds=30):
    """JSON over HTTP, not through a proxy of this computer. A refusal is a RuntimeError."""
    request = urllib.request.Request(
        url, method=method, data=None if body is None else json.dumps(body).encode(),
        headers={"content-type": "application/json"})
    for name, value in (headers or {}).items():
        request.add_unredirected_header(name, value)
    try:
        with stack.reports.HTTP.open(request, timeout=seconds) as response:
            text = response.read().decode()
    except urllib.error.HTTPError as error:
        with error:
            raise RuntimeError(f"{method} {url}: HTTP {error.code}") from None
    except OSError:
        raise RuntimeError(f"{method} {url}: connection failed") from None
    return json.loads(text) if text else None


def until(seconds, action):
    """Repeats an action that may still be refused, for so many seconds."""
    deadline = time.monotonic() + seconds
    while True:
        try:
            return action()
        except (RuntimeError, OSError):
            if time.monotonic() > deadline:
                raise
            time.sleep(1)


class Meter:
    """The container that has the key. See meter.py."""

    def __init__(self, agent, port, budget_micro, logs):
        self.container, self.port = f"meter-{agent}", port
        self.budget, self.logs = budget_micro, logs
        self.url = f"http://127.0.0.1:{port}/admin/task"

    def __enter__(self):
        self.remove()
        try:
            # Only this Docker invocation gets the token. Neither value is in argv.
            token = secrets.token_hex(32)
            self.headers = {"authorization": f"Bearer {token}"}
            docker("run", "--detach", "--name", self.container, "--user", f"{os.getuid()}:{os.getgid()}",
                   "--network", "bridge", "--publish", f"127.0.0.1:{self.port}:8080",
                   "--read-only", "--cap-drop", "ALL", "--security-opt", "no-new-privileges",
                   "--env", "DEEPSEEK_API_KEY", "--env", "METER_ADMIN_TOKEN",
                   "--env", f"METER_BUDGET_MICRO={self.budget}", "--env", "METER_LOG=/log",
                   "--volume", f"{HERE / 'meter.py'}:/meter.py:ro", "--volume", f"{self.logs}:/log",
                   IMAGE, "python3", "-B", "/meter.py", env=os.environ | {"METER_ADMIN_TOKEN": token})
            docker("network", "connect", NETWORK, self.container)
            until(30, self.totals)
        except BaseException:
            self.remove()
            raise
        return self

    def __exit__(self, *error):
        self.remove()

    def remove(self):
        with suppress(RuntimeError):
            docker("rm", "--force", self.container)

    def open(self, task):
        http("POST", self.url, {"name": task, "requests": TASK_REQUESTS, "micro": TASK_MICRO}, self.headers)

    def totals(self):
        return http("GET", self.url, headers=self.headers)

    def settled(self, seconds=UPSTREAM_SECONDS + 30):
        """Allow for the upstream timeout and accounting. A stream can still be pending."""
        deadline = time.monotonic() + seconds
        while True:
            found = self.totals()
            if not found.get("running") or time.monotonic() >= deadline:
                return found
            time.sleep(1)


class UnconfirmedStop(RuntimeError):
    """The agent may still send requests or change the sandbox."""


class CheckerFailure(RuntimeError):
    """Only a normal acceptance or refusal is a verdict."""

    def __init__(self, code):
        self.reason = "checker timeout" if code == "timeout" else "checker failed"
        super().__init__(self.reason)


class Agent:
    """The steps of a task. A subclass knows its sandbox."""

    def __init__(self, meter, logs, profile=None):
        self.meter, self.logs, self.profile = meter, logs, profile

    @staticmethod
    def missing():
        """What the owner has to set before a run, or None."""
        return None

    def attempt(self, task, prompt):
        """What happened in one task, without the numbers of the meter."""
        self.fresh()
        self.must(f"mkdir {WORK}")
        self.must(self.with_task(task, "build"), 300)
        self.meter.open(task)
        started = time.monotonic()
        try:
            found = self.ask(task, prompt)
            found["seconds"] = round(time.monotonic() - started, 1)
            # A timed-out docker exec does not stop the process inside the sandbox.
            self.restart()
        except UnconfirmedStop:
            raise
        except Exception:
            raise UnconfirmedStop("could not confirm the agent stopped") from None
        code, printed = self.execute(self.with_task(task, "check"), CHECK_SECONDS)
        if code not in (0, 1):
            raise CheckerFailure(code)
        reason = None if code == 0 else printed.strip()[-500:] or "exit code 1"
        return found | {"solved": code == 0, "reason": reason}

    def with_task(self, task, action):
        """Copies the task in and returns the command that uses and removes it."""
        self.must(f"rm -rf {TASK_FILES} && mkdir {TASK_FILES}")
        for name in (f"{task}.py", "_cli.py"):
            self.put(f"{TASK_FILES}/{name}", (HERE / "tasks" / name).read_bytes())
        return f"python3 -B {TASK_FILES}/{task}.py {action} {WORK}; code=$?; rm -rf {TASK_FILES}; exit $code"

    def must(self, command, seconds=30):
        code, printed = self.execute(command, seconds)
        if code:
            raise RuntimeError(f"exit code {code} in the sandbox")
        return printed


class Kumonren(Agent):
    name, meter_port = "kumonren", 4322

    def __enter__(self):
        self.stack = stack.Stack(self.profile)
        self.stack.__enter__()
        return self

    def __exit__(self, *error):
        self.stack.__exit__(*error)

    def version(self):
        return repository_version()

    def launcher(self, method, path="", body=None, seconds=120):
        token = {"authorization": f"Bearer {self.stack.settings['LAUNCHER_TOKEN']}"}
        return http(method, f"{stack.LAUNCHER}/v1/sandboxes/local{path}", body, token, seconds)

    def execute(self, command, seconds):
        done = self.launcher(
            "POST", "/commands", {"command": command, "timeout_seconds": seconds}, seconds + 60)
        return "timeout" if done["timed_out"] else done["exit_code"], done["output"]

    def put(self, path, data):
        text = base64.b64encode(data).decode()
        for start in range(0, len(text), PIECE):
            self.must(f"printf %s {text[start:start + PIECE]} >> {path}.base64")
        self.must(f"base64 --decode {path}.base64 > {path} && rm {path}.base64")

    def start(self):
        def started():
            self.launcher("PUT")
            self.must("true")
        until(120, started)

    def restart(self):
        until(60, lambda: self.launcher("POST", "/stop"))
        # The launcher settles the command of a stopped turn only when it sees the
        # sandbox stopped. A start before that blocks every later claim.
        until(90, self.settled)
        self.start()

    def settled(self):
        if self.stack.rows("select operation_id from sessions.sandbox_operation where finished_at is null"):
            raise RuntimeError("a sandbox operation is still unsettled")

    def fresh(self):
        self.start()
        self.restart()
        # The output of a command of the launcher is a file /tmp/tmp.*, also now.
        self.must("chmod -R u+rwX /sandbox && find /sandbox -mindepth 1 -delete && "
                  "find /tmp -mindepth 1 -maxdepth 1 -user $(id -u) ! -name 'tmp.*' -exec rm -rf {} +", 120)
        if self.must("ls -A /sandbox").strip():
            raise RuntimeError("/sandbox is not empty")

    def ended(self, session, seconds):
        """The turn when it has ended, or as it is after `seconds`. One lost answer is no end."""
        deadline = time.monotonic() + seconds
        while True:
            turn = until(60, lambda: self.stack.session(session))["messages"][0]["turn"]
            if turn["state"] not in ("running", "stopping") or time.monotonic() > deadline:
                return turn
            time.sleep(1)

    def ask(self, task, prompt):
        session = f"compare-{task.replace('_', '-')}"
        self.stack.send(session, prompt)
        turn = self.ended(session, TASK_SECONDS)
        state = turn["state"]
        if state in ("running", "stopping"):
            until(60, lambda: self.stack.stop(session, turn["turn_id"]))
            turn = self.ended(session, 60)
            state = "timeout"
        (self.logs / f"{task}.json").write_text(json.dumps(turn, ensure_ascii=False, indent=1), encoding="utf-8")
        if turn["state"] in ("running", "stopping"):
            raise UnconfirmedStop(f"the turn is still {turn['state']} after stop")
        return {"end": state, "failure": turn.get("code")}


class OhMyPi(Agent):
    name, meter_port = "omp", 4323
    container = "compare-omp"

    @staticmethod
    def missing():
        if not Path(os.environ.get("OMP_BINARY", "")).is_file():
            return "set OMP_BINARY to the file of oh-my-pi"
        return None

    def __enter__(self):
        self.binary = Path(os.environ["OMP_BINARY"]).resolve()
        return self

    def __exit__(self, *error):
        self.remove()

    def remove(self):
        with suppress(RuntimeError):
            docker("rm", "--force", "--volumes", self.container)

    def version(self):
        self.fresh()
        return self.must("omp --version").strip()

    def fresh(self):
        self.remove()
        # The agent itself lives in this sandbox and needs memory. Kumonren works
        # from outside of its sandbox, which has 1 CPU and 1 GB.
        docker("run", "--detach", "--init", "--name", self.container, "--user", "10001:10001", "--network", NETWORK,
               "--cpus", "1", "--memory", "2g", "--pids-limit", "512", "--cap-drop", "ALL",
               "--security-opt", "no-new-privileges", "--tmpfs", "/tmp:rw,exec,nosuid,nodev,mode=1777",
               "--env", "HOME=/sandbox", "--env", "PI_CODING_AGENT_DIR=/tmp/omp",
               "--volume", f"{self.binary}:/usr/local/bin/omp:ro", IMAGE, "sleep", "infinity")
        self.must("find /sandbox -mindepth 1 -delete && mkdir /tmp/omp")
        for name, text in OMP_MODELS.items():
            self.put(f"/tmp/omp/{name}", text.encode())

    def execute(self, command, seconds):
        command = ["docker", "exec", self.container, "timeout", "--kill-after=5", str(seconds), "bash", "-c", command]
        done = subprocess.run(command, stdin=subprocess.DEVNULL, stdout=subprocess.PIPE,
                              stderr=subprocess.STDOUT, timeout=seconds + 60)
        return "timeout" if done.returncode == 124 else done.returncode, done.stdout.decode(errors="replace")

    def put(self, path, data):
        command = ["docker", "exec", "--interactive", self.container, "bash", "-c", f"cat > {shlex.quote(path)}"]
        subprocess.run(command, input=data, check=True, capture_output=True, timeout=60)

    def restart(self):
        docker("restart", "--time", "1", self.container)

    def ask(self, task, prompt):
        command = [part.replace("{prompt}", prompt) for part in OMP_COMMAND]
        with open(self.logs / f"{task}.jsonl", "wb") as output, open(self.logs / f"{task}.stderr", "wb") as errors:
            try:
                done = subprocess.run(
                    ["docker", "exec", "--workdir", WORK, self.container, *command],
                    stdin=subprocess.DEVNULL, stdout=output, stderr=errors, timeout=TASK_SECONDS)
                return {"end": done.returncode, "failure": None}
            except subprocess.TimeoutExpired:
                return {"end": "timeout", "failure": None}


AGENTS = {agent.name: agent for agent in (Kumonren, OhMyPi)}


def repository_version():
    def git(*arguments):
        command = ["git", "-C", str(stack.REPOSITORY), *arguments]
        return subprocess.run(command, check=True, capture_output=True, text=True).stdout.strip()
    return git("rev-parse", "HEAD") + ("-changed" if git("status", "--porcelain") else "")
